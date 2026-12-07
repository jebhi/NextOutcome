import SwiftUI
import MarketsDomain
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import DesignSystem

/// Read-only event discussion shown by the event detail's Chat page.
public struct EventChatCommentsView: View {
    @Bindable private var viewModel: SocialStripViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isActive

    public init(viewModel: SocialStripViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let count = viewModel.commentsTotalCount {
                    Text("\(count.formatted(.number.notation(.compactName))) comments").font(.subheadline.bold())
                }
                Spacer()
                Menu {
                    Picker("Sort", selection: $viewModel.commentSort) {
                        Text("Newest").tag(CommentSort.newest)
                        Text("Most liked").tag(CommentSort.mostLiked)
                    }
                    Toggle("Holders", isOn: $viewModel.commentsHoldersOnly)
                    Button("Refresh comments", systemImage: "arrow.clockwise") { Task { await viewModel.refreshComments() } }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease").frame(width: 44, height: 44)
                }.accessibilityLabel("Comments")
            }
            .foregroundStyle(DSColor.textSecondary)

            DiscussionComments(
                viewModel: viewModel,
                emptyContent: AnyView(ChatEmptyState()),
                showsReplyThreads: true
            )
        }
        .padding(.horizontal, DSLayout.margin)
        .task(id: "\(ObjectIdentifier(viewModel)):\(scenePhase == .active):\(isActive)") {
            guard scenePhase == .active, isActive else {
                viewModel.cancelCommentRequests()
                return
            }
            await viewModel.loadIfNeeded(.comments)
        }
        .onDisappear {
            viewModel.cancelCommentRequests()
        }
    }
}

@MainActor
private struct ChatEmptyState: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: DSLayout.spacing) {
#if canImport(UIKit)
            if let image = ChatEmptyIllustration.image(displayScale: displayScale) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 100, height: 100)
                    .accessibilityHidden(true)
            }
#elseif canImport(AppKit)
            if let image = ChatEmptyIllustration.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 100, height: 100)
                    .accessibilityHidden(true)
            }
#endif

            Text("No comments yet.")
                .font(DSFont.subheadline)
                .foregroundStyle(DSColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
private enum ChatEmptyIllustration {
#if canImport(UIKit)
    private static var images: [Int: UIImage] = [:]

    static func image(displayScale: CGFloat) -> UIImage? {
        let scaleKey = max(100, Int((displayScale * 100).rounded()))
        if let image = images[scaleKey] { return image }

        guard let url = Bundle.main.url(
            forResource: "chat-empty-illo",
            withExtension: "pdf",
            subdirectory: "ShellAssets"
        ),
        let document = CGPDFDocument(url as CFURL),
        let page = document.page(at: 1) else { return nil }

        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }

        let imageScale = CGFloat(scaleKey) / 100
        let imageSize = CGSize(width: 100, height: 100)
        let format = UIGraphicsImageRendererFormat()
        format.scale = imageScale
        let image = UIGraphicsImageRenderer(size: imageSize, format: format).image { context in
            let cg = context.cgContext
            let scale = min(imageSize.width / box.width, imageSize.height / box.height)
            cg.translateBy(x: (imageSize.width - box.width * scale) / 2,
                           y: (imageSize.height + box.height * scale) / 2)
            cg.scaleBy(x: scale, y: -scale)
            cg.translateBy(x: -box.minX, y: -box.minY)
            cg.drawPDFPage(page)
        }
        images[scaleKey] = image
        return image
    }
#elseif canImport(AppKit)
    /// AppKit loads the PDF as a native vector-backed image and resolves it at display size.
    static let image: NSImage? = {
        guard let url = Bundle.main.url(
            forResource: "chat-empty-illo",
            withExtension: "pdf",
            subdirectory: "ShellAssets"
        ) else { return nil }

        return NSImage(contentsOf: url)
    }()
#endif
}
