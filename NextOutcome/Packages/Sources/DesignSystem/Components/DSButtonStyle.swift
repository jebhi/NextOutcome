//
//  DSButtonStyle.swift
//  NextOutcome
//
//  Created by Sok Pich on 30/06/2026.
//

import SwiftUI

/// The shared body of the app's full-width action button styles: a raised pill that
/// presses down onto its lip, lit by a colored glow. The three styles below differ only
/// in colour and glow, so the layout lives here once.
///
/// The face is a **flat** fill, matching the sports moneyline `PriceButton`s. A vertical
/// gradient would shade the pill light-to-dark on its own, reading as a bevel on top of
/// the lip's depth — depth belongs to the lip alone.
private struct DSActionButtonBody: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let tint: Color

    var body: some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .font(DSFont.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DSLayout.spacingXSmall)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(tint)
    }
}

/// The app's standard full-width primary action button style: a raised accent-colored
/// pill with a glow that presses down when tapped. Use this via
/// `.buttonStyle(DSPrimaryButtonStyle())` for the main call-to-action on a screen
/// (e.g. "Continue", "Confirm").
public struct DSPrimaryButtonStyle: PrimitiveButtonStyle {
    public init() {}
    /// Builds the styled button appearance from the button's label and press state.
    /// - Parameter configuration: Supplied by SwiftUI; contains the button's label
    ///   view and whether it's currently pressed.
    /// - Returns: The fully styled button view.
    public func makeBody(configuration: Configuration) -> some View {
        DSActionButtonBody(
            configuration: configuration,
            tint: DSColor.accent
        )
    }
}

/// A full-width button style for the "Buy Yes" trading action: a raised flat green
/// pill with a green glow. Use via `.buttonStyle(DSBuyYesButtonStyle())` on
/// the order ticket's "Yes" buy button.
public struct DSBuyYesButtonStyle: PrimitiveButtonStyle {
    public init() {}
    /// Builds the styled button appearance from the button's label and press state.
    /// - Parameter configuration: Supplied by SwiftUI; contains the button's label
    ///   view and whether it's currently pressed.
    /// - Returns: The fully styled button view.
    public func makeBody(configuration: Configuration) -> some View {
        DSActionButtonBody(
            configuration: configuration,
            tint: DSColor.positive
        )
    }
}

/// A full-width button style for the "Buy No" trading action: a raised flat red
/// pill with a red glow. Use via `.buttonStyle(DSBuyNoButtonStyle())` on the order
/// ticket's "No" buy button.
public struct DSBuyNoButtonStyle: PrimitiveButtonStyle {
    public init() {}
    /// Builds the styled button appearance from the button's label and press state.
    /// - Parameter configuration: Supplied by SwiftUI; contains the button's label
    ///   view and whether it's currently pressed.
    /// - Returns: The fully styled button view.
    public func makeBody(configuration: Configuration) -> some View {
        DSActionButtonBody(
            configuration: configuration,
            tint: DSColor.negative
        )
    }
}
