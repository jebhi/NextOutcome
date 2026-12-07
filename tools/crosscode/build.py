"""Build NextOutcome with CrossCode's WSL Swift/iOS SDK pipeline; no desktop UI.

Windows usage: python tools/crosscode/build.py
The source snapshot and compiler cache stay in WSL. The fresh unsigned IPA,
build log, and verification metadata are written back to the workspace.
"""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
import time
import tempfile
import uuid
import zipfile


ROOT = Path(__file__).resolve().parents[2]
BUILD_NUMBER = sys.argv[sys.argv.index("--build-number") + 1] if "--build-number" in sys.argv else "110"
assert BUILD_NUMBER.isdecimal() and int(BUILD_NUMBER) > 0
MODULES = (
    "DesignSystem", "Networking", "SharedDomain", "MarketsDomain", "MarketsData",
    "MarketsPresentation", "OrderbookDomain", "OrderbookData", "OrderbookPresentation",
    "PortfolioDomain", "PortfolioData", "PortfolioPresentation", "TradingDomain",
    "TradingData", "TradingPresentation", "LiveStatsDomain", "LiveStatsData",
    "LiveStatsPresentation", "LiveActivityDomain", "LiveActivityData", "LiveActivityPresentation",
)
# The Live Activity / Dynamic Island extension links only what its views need.
WIDGET_MODULES = ("LiveActivityDomain", "LiveActivityPresentation")
WIDGET_PRODUCT = "NextOutcomeWidgets"


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def macho_facts(data):
    """Return (signed, uuid, build versions) of a thin arm64 Mach-O image."""
    magic, cpu, _, _, command_count, _, _, _ = struct.unpack_from("<8I", data)
    assert magic == 0xFEEDFACF and cpu == 0x0100000C, "Expected an arm64 Mach-O executable"
    offset = 32
    signed = False
    target_versions = None
    executable_uuid = None
    for _ in range(command_count):
        cmd, size = struct.unpack_from("<II", data, offset)
        signed |= cmd == 0x1D
        if cmd == 0x1B:
            executable_uuid = str(uuid.UUID(bytes=data[offset + 8:offset + 24]))
        if cmd == 0x32:
            _, _, platform, minimum_os, linked_sdk, _ = struct.unpack_from("<6I", data, offset)
            target_versions = {"platform": platform, "minimum_os": minimum_os, "linked_sdk": linked_sdk}
        offset += size
    return signed, executable_uuid, target_versions


def verified_resource_baseline():
    records = sorted((ROOT / "build" / "crosscode").glob("build*.json"),
                     key=lambda p: int(re.search(r"build(\d+)", p.name)[1]), reverse=True)
    for record_path in records:
        record = json.loads(record_path.read_text(encoding="utf-8"))
        candidate = ROOT / Path(record["ipa"]).name
        if candidate.is_file() and sha256(candidate) == record["sha256"]:
            return candidate
    raise RuntimeError("No verified resource IPA is available; preserve an existing verified build for app icons")


def windows_main():
    script = "/mnt/" + str(Path(__file__).resolve()).replace("\\", "/")
    script = script.replace("/mnt/C:/", "/mnt/c/", 1)
    command = "python3 -I " + shlex.quote(script) + " --linux --build-number " + shlex.quote(BUILD_NUMBER)
    if "--check" in sys.argv: command += " --check"
    return subprocess.call(["wsl.exe", "-d", "Ubuntu-24.04", "--", "bash", "-lc", command])


def linux_main():
    started = time.time()
    output_dir = ROOT / "build" / "crosscode"
    output_dir.mkdir(parents=True, exist_ok=True)
    log_path = output_dir / ("build" + BUILD_NUMBER + ".log")
    result_path = output_dir / ("build" + BUILD_NUMBER + ".json")
    assert not result_path.exists(), "Use a new build number to preserve verified products"
    input_files = [ROOT / "NextOutcome" / "Packages" / "Package.swift",
                   ROOT / "NextOutcome" / "NextOutcome" / "Info.plist",
                   ROOT / "NextOutcome" / "NextOutcome.xcodeproj" / "project.pbxproj"]
    localization_folders = sorted((ROOT / "NextOutcome" / "NextOutcome").glob("*.lproj"))
    assert {"en.lproj", "zh-Hans.lproj"}.issubset({folder.name for folder in localization_folders})
    for folder in localization_folders:
        input_files += sorted(folder.rglob("*"))
    input_hashes = {str(p.relative_to(ROOT)): sha256(p) for p in input_files if p.is_file()}
    baseline = verified_resource_baseline()
    baseline_hash = sha256(baseline)
    with zipfile.ZipFile(baseline) as previous:
        assert previous.testzip() is None, "Resource baseline failed its CRC check"
        info = plistlib.loads(previous.read("Payload/NextOutcome.app/Info.plist"))
        app_icons = {Path(name).name: previous.read(name) for name in previous.namelist()
                     if re.fullmatch(r"Payload/NextOutcome\.app/AppIcon[^/]*\.png", name)}
        assert app_icons, "Resource baseline has no app icons"
    cache = Path.home() / ".cache" / "nextoutcome-crosscode"
    cache.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix="project-build" + BUILD_NUMBER + "-", dir=cache))
    shutil.copytree(ROOT / "NextOutcome" / "NextOutcome" / "App", stage / "Sources")
    widget_root = ROOT / "NextOutcome" / WIDGET_PRODUCT
    shutil.copytree(widget_root, stage / "WidgetSources")
    shutil.copytree(
        ROOT / "NextOutcome" / "Packages", stage / "Packages",
        ignore=shutil.ignore_patterns(".build", ".swiftpm", ".DS_Store"),
    )
    # The gallery contains only Xcode canvases. Their macOS macro plugin cannot run
    # in CrossCode's Linux host; ordinary views and their DEBUG guards stay intact.
    package_manifest = stage / "Packages" / "Package.swift"
    package_text = package_manifest.read_text()
    gallery_target = '.target(name: "DesignSystem"),'
    assert package_text.count(gallery_target) == 1
    package_manifest.write_text(package_text.replace(
        gallery_target, '.target(name: "DesignSystem", exclude: ["Preview"]),'
    ))
    source_folders = (ROOT / "NextOutcome" / "NextOutcome" / "App",
                      ROOT / "NextOutcome" / "Packages" / "Sources", widget_root)
    source_hashes = {
        str(p.relative_to(ROOT)): sha256(p)
        for folder in source_folders
        for p in sorted(folder.rglob("*.swift"))
    }
    for relative, digest in source_hashes.items():
        original = ROOT / relative
        if original.is_relative_to(ROOT / "NextOutcome" / "NextOutcome" / "App"):
            staged = stage / "Sources" / original.relative_to(ROOT / "NextOutcome" / "NextOutcome" / "App")
        elif original.is_relative_to(widget_root):
            staged = stage / "WidgetSources" / original.relative_to(widget_root)
        else:
            staged = stage / "Packages" / original.relative_to(ROOT / "NextOutcome" / "Packages")
        assert sha256(staged) == digest, "Source changed while staging: " + relative
    icon_sources = ROOT / "NextOutcome" / "NextOutcome" / "Resources" / "PerpetualIcons"
    assert icon_sources.is_dir(), "Official perpetual icon resources are missing"
    icon_files = sorted(p for p in icon_sources.rglob("*") if p.is_file())
    assert any(p.suffix == ".png" for p in icon_files), "Official PNG icons are missing"
    resource_hashes = {str(p.relative_to(ROOT)): sha256(p) for p in icon_files}
    launch_sources = ROOT / "NextOutcome" / "NextOutcome" / "Resources" / "LaunchAssets"
    launch_files = sorted(p for p in launch_sources.rglob("*") if p.is_file())
    for relative in ["Basketball/nba_ball.usdz", "Helmet/polymarket_helmet.usdz",
                     "Basketball/nba_ball_motion.json", "Basketball/nba_ball_grade.png", "Basketball/nba_ball_probe.hdr",
                     "Brand/LaunchGlyph.pdf", "Brand/LaunchWordmark.pdf", "Brand/LaunchBrand.png",
                     "Brand/launch-logo.png", "Brand/launch-logo-text-only.png", "LaunchScreen.storyboardc/Info.plist"]:
        assert (launch_sources / relative).is_file(), "Required native launch resource is missing: " + relative
    resource_hashes.update({str(p.relative_to(ROOT)): sha256(p) for p in launch_files})
    shell_sources = ROOT / "NextOutcome" / "NextOutcome" / "Resources" / "ShellAssets"
    assert shell_sources.is_dir(), "Native shell icon resources are missing"
    shell_files = sorted(p for p in shell_sources.rglob("*") if p.is_file())
    assert sum(p.suffix == ".pdf" for p in shell_files) >= 10, "Native category vectors are missing"
    resource_hashes.update({str(p.relative_to(ROOT)): sha256(p) for p in shell_files})
    products = ",\n".join(
        '            .product(name: "' + name + '", package: "Packages")' for name in MODULES
    )
    widget_products = ",\n".join(
        '            .product(name: "' + name + '", package: "Packages")' for name in WIDGET_MODULES
    )
    manifest = '''// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "NextOutcomeCrossCode",
    platforms: [.iOS(.v26)],
    products: [.executable(name: "NextOutcome", targets: ["NextOutcome"]),
               .executable(name: "WIDGET", targets: ["WIDGET"])],
    dependencies: [.package(path: "Packages")],
    targets: [.executableTarget(
        name: "NextOutcome",
        dependencies: [
PRODUCTS
        ],
        path: "Sources",
        swiftSettings: [
            .swiftLanguageMode(.v5),
            .defaultIsolation(MainActor.self),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault")
        ]
    ), .executableTarget(
        name: "WIDGET",
        dependencies: [
WIDGET_PRODUCTS
        ],
        path: "WidgetSources",
        swiftSettings: [
            .swiftLanguageMode(.v5),
            .defaultIsolation(MainActor.self),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault")
        ],
        // Extensions start in Foundation's NSExtensionMain, which finds the @main
        // WidgetBundle through the __swift5_entry section, as Xcode links them.
        linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]
    )]
)
'''.replace("WIDGET_PRODUCTS", widget_products).replace("PRODUCTS", products).replace("WIDGET", WIDGET_PRODUCT)
    (stage / "Package.swift").write_text(manifest)
    project = (ROOT / "NextOutcome" / "NextOutcome.xcodeproj" / "project.pbxproj").read_text()
    bundle_id = re.search(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", project)[1].strip('"')
    version = re.search(r"MARKETING_VERSION = ([^;]+);", project)[1].strip('"')
    (stage / "crosscode.toml").write_text(
        'format_version = 1\n\n[project]\nversion_num = "' + BUILD_NUMBER
        + '"\nversion_string = "' + version + '"\nbundle_id = "' + bundle_id + '"\n'
    )
    swift = shutil.which("swift")
    assert swift, "CrossCode's Swift toolchain was not found"
    toolchain = subprocess.check_output([swift, "--version"], text=True).strip()
    sdk = subprocess.check_output(
        [swift, "sdk", "configure", "--show-configuration", "darwin", "arm64-apple-ios"], text=True
    ).strip()
    # Each checkout builds in its own SwiftPM scratch so parallel worktrees never share
    # one build lock or overwrite each other's products.
    scratch = cache / ("swift-build" if ROOT.name == "polymarketapp" else "swift-build-" + ROOT.name)
    command = [swift, "build", "-c", "release", "--swift-sdk", "arm64-apple-ios",
               "--product", "NextOutcome", "--scratch-path", str(scratch), "-j", "4",
               "-Xswiftc", "-Xfrontend", "-Xswiftc", "-enable-cross-import-overlays"]
    widget_command = command[:command.index("--product") + 1] + [WIDGET_PRODUCT] + command[command.index("--product") + 2:]
    executable = scratch / "arm64-apple-ios" / "release" / "NextOutcome"
    widget_executable = scratch / "arm64-apple-ios" / "release" / WIDGET_PRODUCT
    # A per-build source stamp requires a fresh link without deleting prior products.
    (stage / "Sources" / "BuildStamp.swift").write_text('enum BuildStamp { static let value = "' + BUILD_NUMBER + ':' + str(started) + '" }')
    (stage / "WidgetSources" / "BuildStamp.swift").write_text('enum BuildStamp { static let value = "' + BUILD_NUMBER + ':' + str(started) + '" }')
    with log_path.open("w") as log:
        for line in (toolchain, sdk, "Command: " + shlex.join(command), "Command: " + shlex.join(widget_command)):
            print(line, flush=True)
            log.write(line + "\n")
        code = 0
        for step in (command, widget_command):
            process = subprocess.Popen(step, cwd=stage, stdout=subprocess.PIPE,
                                       stderr=subprocess.STDOUT, text=True, bufsize=1)
            for line in process.stdout:
                print(line, end="", flush=True)
                log.write(line)
                log.flush()
            code = process.wait()
            if code:
                break
    if code:
        print("Build failed. Full log: " + str(log_path), flush=True)
        return code
    assert executable.is_file() and executable.stat().st_mtime >= started
    assert widget_executable.is_file() and widget_executable.stat().st_mtime >= started
    if "--check" in sys.argv:
        print("IOS COMPILE CHECK SUCCEEDED", flush=True)
        return 0
    data = executable.read_bytes()
    signed, executable_uuid, target_versions = macho_facts(data)
    widget_data = widget_executable.read_bytes()
    widget_signed, widget_uuid, widget_versions = macho_facts(widget_data)
    for is_signed, image_uuid, versions in ((signed, executable_uuid, target_versions),
                                            (widget_signed, widget_uuid, widget_versions)):
        assert not is_signed, "Unexpected code signature in CrossCode's ordinary build"
        assert image_uuid, "Mach-O UUID is required to match device crash reports"
        assert versions and versions["platform"] == 2
        assert versions["minimum_os"] >> 16 == 26, "iOS deployment version must be 26"
        assert versions["linked_sdk"] >> 16 == 26, "Linked SDK must be 26 for native Liquid Glass"
    # The extension must enter through NSExtensionMain and carry the @main WidgetBundle record.
    assert b"_NSExtensionMain" in widget_data and b"__swift5_entry" in widget_data, "Widget extension entry is missing"
    for framework in (b"/WidgetKit.framework/WidgetKit", b"/ActivityKit.framework/ActivityKit"):
        assert framework in widget_data, "Widget extension does not link " + framework.decode()
    # Swift can encode short strings in machine instructions; inspect long literals
    # here and verify every source file against the exact build snapshot below.
    for identifier in (b"account.settings", b"settings.appearance", b"home.hotMarketsCarousel"):
        assert identifier in data, "Current UI identifier missing: " + identifier.decode()
    for symbol in (b"GlassButtonStyle", b"GlassProminentButtonStyle"):
        assert symbol in data, "Native Liquid Glass symbol missing: " + symbol.decode()
    resources = stage / "Resources"
    resources.mkdir()
    assert info["CFBundleIdentifier"] == bundle_id, "Resource baseline belongs to a different app"
    for name, icon_data in app_icons.items():
        (resources / name).write_bytes(icon_data)
    # Only unchanged icons are reused. Localization and executable come from this build.
    for folder in localization_folders:
        shutil.copytree(folder, resources / folder.name)
    shutil.copytree(icon_sources, resources / "PerpetualIcons")
    shutil.copytree(launch_sources, resources / "LaunchAssets")
    shutil.copytree(shell_sources, resources / "ShellAssets")
    # The original storyboard's UIImageNibPlaceholder looks up these names at bundle root.
    launch_symbol_images = sorted((launch_sources / "Brand").glob("launch-logo*.png"))
    for image in launch_symbol_images:
        shutil.copy2(image, resources / image.name)
    info.update(plistlib.loads((ROOT / "NextOutcome" / "NextOutcome" / "Info.plist").read_bytes()))
    info.update(CFBundleIdentifier=bundle_id, CFBundleVersion=BUILD_NUMBER,
                CFBundleShortVersionString=version, MinimumOSVersion="26.0",
                CFBundleDevelopmentRegion="en",
                CFBundleLocalizations=[folder.stem for folder in localization_folders])
    info.pop("UIDesignRequiresCompatibility", None)
    (stage / "Info.plist").write_bytes(plistlib.dumps(info))
    payload = stage / ".crosscode" / "Payload" / "NextOutcome.app"
    payload.mkdir(parents=True)
    shutil.copy2(executable, payload / "NextOutcome")
    os.chmod(payload / "NextOutcome", 0o755)
    shutil.copy2(stage / "Info.plist", payload / "Info.plist")
    shutil.copytree(resources, payload, dirs_exist_ok=True)
    appex = payload / "PlugIns" / (WIDGET_PRODUCT + ".appex")
    appex.mkdir(parents=True)
    shutil.copy2(widget_executable, appex / WIDGET_PRODUCT)
    os.chmod(appex / WIDGET_PRODUCT, 0o755)
    widget_bundle_id = bundle_id + ".Widgets"
    widget_info = {
        "CFBundleDevelopmentRegion": "en", "CFBundleDisplayName": "NextOutcome",
        "CFBundleExecutable": WIDGET_PRODUCT, "CFBundleIdentifier": widget_bundle_id,
        "CFBundleInfoDictionaryVersion": "6.0", "CFBundleName": WIDGET_PRODUCT,
        "CFBundlePackageType": "XPC!", "CFBundleShortVersionString": version, "CFBundleVersion": BUILD_NUMBER,
        "CFBundleSupportedPlatforms": ["iPhoneOS"], "DTPlatformName": "iphoneos", "MinimumOSVersion": "26.0",
        "UIDeviceFamily": [1, 2], "UIRequiredDeviceCapabilities": ["arm64"],
        "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"},
    }
    (appex / "Info.plist").write_bytes(plistlib.dumps(widget_info))
    ipa = ROOT / ("NextOutcome-" + version + "-build" + BUILD_NUMBER + ".ipa")
    with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED) as archive:
        for p in sorted(payload.rglob("*")):
            if p.is_file():
                archive.write(p, str(p.relative_to(payload.parent.parent)))
    with zipfile.ZipFile(ipa) as archive:
        assert archive.testzip() is None
        assert archive.read("Payload/NextOutcome.app/NextOutcome") == data
        packed_info = plistlib.loads(archive.read("Payload/NextOutcome.app/Info.plist"))
        assert packed_info["CFBundleVersion"] == BUILD_NUMBER
        assert packed_info["MinimumOSVersion"] == "26.0"
        assert packed_info.get("NSSupportsLiveActivities") is True, "Live Activities are not declared"
        widget_member = "Payload/NextOutcome.app/PlugIns/" + WIDGET_PRODUCT + ".appex/"
        assert archive.read(widget_member + WIDGET_PRODUCT) == widget_data
        packed_widget = plistlib.loads(archive.read(widget_member + "Info.plist"))
        assert packed_widget["CFBundleIdentifier"].startswith(packed_info["CFBundleIdentifier"] + ".")
        assert packed_widget["CFBundleVersion"] == BUILD_NUMBER
        assert packed_widget["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
        for name, icon_data in app_icons.items():
            assert archive.read("Payload/NextOutcome.app/" + name) == icon_data
        for folder in localization_folders:
            for localized_file in sorted(folder.rglob("*")):
                if localized_file.is_file():
                    packed_name = "Payload/NextOutcome.app/" + str(localized_file.relative_to(folder.parent))
                    assert archive.read(packed_name) == localized_file.read_bytes()
        for image in launch_symbol_images:
            assert archive.read("Payload/NextOutcome.app/" + image.name) == image.read_bytes()
        for icon in icon_files:
            packed_name = "Payload/NextOutcome.app/PerpetualIcons/" + str(icon.relative_to(icon_sources))
            assert archive.read(packed_name) == icon.read_bytes(), "Packaged icon differs: " + icon.name
    for asset in launch_files:
        with zipfile.ZipFile(ipa) as archive:
            packed_name = "Payload/NextOutcome.app/LaunchAssets/" + str(asset.relative_to(launch_sources))
            assert archive.read(packed_name) == asset.read_bytes(), "Packaged launch asset differs: " + asset.name
    for asset in shell_files:
        with zipfile.ZipFile(ipa) as archive:
            packed_name = "Payload/NextOutcome.app/ShellAssets/" + str(asset.relative_to(shell_sources))
            assert archive.read(packed_name) == asset.read_bytes(), "Packaged shell asset differs: " + asset.name
    for relative, digest in source_hashes.items():
        assert sha256(ROOT / relative) == digest, "Source changed during build: " + relative
    for relative, digest in resource_hashes.items():
        assert sha256(ROOT / relative) == digest, "Resource changed during build: " + relative
    for relative, digest in input_hashes.items():
        assert sha256(ROOT / relative) == digest, "Build configuration changed during build: " + relative
    assert set(source_hashes) == {
        str(p.relative_to(ROOT))
        for folder in source_folders
        for p in folder.rglob("*.swift")
    }, "Source file set changed during build"
    assert set(resource_hashes) == {
        str(p.relative_to(ROOT)) for folder in (icon_sources, launch_sources, shell_sources)
        for p in folder.rglob("*") if p.is_file()
    }, "Resource file set changed during build"
    result = {"ipa": str(ipa), "bytes": ipa.stat().st_size, "sha256": sha256(ipa),
              "version": version, "build": BUILD_NUMBER, "signed": signed,
              "architecture": "arm64", "executable_uuid": executable_uuid,
              "widget_extension": {"bundle_id": widget_bundle_id, "executable_uuid": widget_uuid,
                                   "target_versions": widget_versions},
              "resource_baseline": str(baseline), "resource_baseline_sha256": baseline_hash,
              "toolchain": toolchain, "sdk": sdk,
              "target_versions": target_versions,
              "seconds": round(time.time() - started, 1), "source_sha256": source_hashes,
              "resource_sha256": resource_hashes, "configuration_sha256": input_hashes}
    (output_dir / ("build" + BUILD_NUMBER + ".json")).write_text(json.dumps(result, indent=2))
    print("BUILD AND IPA VERIFICATION SUCCEEDED", flush=True)
    print(json.dumps({k: v for k, v in result.items() if k not in ("source_sha256", "resource_sha256")}, indent=2), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(windows_main() if os.name == "nt" else linux_main())
