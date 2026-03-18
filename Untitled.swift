//
//  VaultTheme.swift
//  NotesGary
//
//  Created by Gary Makinson on 2026-02-25.
//

import SwiftUI

struct VaultTheme {
    
    static let background = RadialGradient(
        colors: [Color.black, Color.purple.opacity(0.55)],
        center: .top,
        startRadius: 100,
        endRadius: 700
    )
    
    static let primaryGradient = LinearGradient(
        colors: [Color.cyan, Color.blue],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    
    static let glassStroke = Color.white.opacity(0.15)
    
    static let subtleText = Color.white.opacity(0.65)
    static let secondaryText = Color.white.opacity(0.45)
}

extension View {
    func vaultCardStyle() -> some View {
        self
            .padding()
            .background(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(VaultTheme.glassStroke, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
