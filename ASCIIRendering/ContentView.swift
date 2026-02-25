//
//  ContentView.swift
//  ASCIIRendering
//
//  Created by user on 25/02/2026.
//

import SwiftUI

enum RendererChoice: String, CaseIterable, Identifiable {
    case torus = "Torus"
    case cube  = "Cube"
    var id: Self { self }
}

struct ContentView: View {
    @State private var choice: RendererChoice = .torus

    // Keep renderers alive across SwiftUI updates
    @State private var torusRenderer = TorusRenderer()
    @State private var cubeRenderer  = CubeRenderer()

    private var activeRenderer: ASCIIRenderer {
        switch choice {
        case .torus: return torusRenderer
        case .cube:  return cubeRenderer
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            ASCIIMetalView(renderer: activeRenderer)
                .ignoresSafeArea()

            Picker("Shape", selection: $choice) {
                ForEach(RendererChoice.allCases) { c in
                    Text(c.rawValue).tag(c)
                }
            }
            .pickerStyle(.segmented)
            .padding()
            .background(.ultraThinMaterial)
        }
    }
}

#Preview {
    ContentView()
}
