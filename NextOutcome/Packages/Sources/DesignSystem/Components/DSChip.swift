//
//  DSChip.swift
//  NextOutcome
//
//  Created by Sok Pich on 30/06/2026.
//

import SwiftUI

/// A compact system button for a filter choice.
public struct DSChip: View {
    /// The text shown on the chip.
    let label: String
    let systemImage: String?
    /// Whether this chip is selected.
    let isActive: Bool
    /// Called when the chip is tapped.
    let action: () -> Void

    /// Creates a chip.
    /// - Parameters:
    ///   - label: The text to display.
    ///   - systemImage: An optional SF Symbol accompanying the label.
    ///   - isActive: Whether to render the active (highlighted) style.
    ///   - action: Called when the chip is tapped.
    public init(_ label: String, systemImage: String? = nil, isActive: Bool, action: @escaping () -> Void) {
        self.label = label
        self.systemImage = systemImage
        self.isActive = isActive
        self.action = action
    }

    public var body: some View {
        if isActive {
            button
                .buttonStyle(.glassProminent)
                .accessibilityAddTraits(.isSelected)
        } else {
            button.buttonStyle(.glass)
        }
    }

    private var button: some View {
        Button(action: action) {
            if let systemImage {
                Label(LocalizedStringKey(label), systemImage: systemImage)
            } else {
                Text(LocalizedStringKey(label))
            }
        }
            .controlSize(.small)
            .buttonBorderShape(.capsule)
    }
}
