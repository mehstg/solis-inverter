//
//  ContentView.swift
//  SolisMonitor
//
//  Like the reference program, the monitor is a fixed 640 × 512 screen near the top of
//  the display. It is scaled to the phone's width, not stretched to fill the display.
//

import SwiftUI

struct ContentView: View {
    let inverter: SolisInverter

    @State private var page = 0
    @State private var showingSettings = false

    /// Space kept between the screen and the sides of the phone.
    private static let sideMargin: CGFloat = 8
    /// Gap between the status bar and the top of the screen.
    private static let topMargin: CGFloat = 24

    var body: some View {
        GeometryReader { proxy in
            let available = CGSize(width: proxy.size.width - 2 * Self.sideMargin,
                                   height: proxy.size.height - Self.topMargin)
            let scale = ReferenceScreen.scale(toFit: available)
            VStack(spacing: 14) {
                MonitorScreen(inverter: inverter, page: $page, scale: scale) { showingSettings = true }
                // Below the screen, so a message never moves the screen itself.
                StatusBanner(inverter: inverter)
                    .padding(.horizontal, Self.sideMargin)
                Spacer(minLength: 0)
            }
            .padding(.top, Self.topMargin)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: $showingSettings) {
            SettingsView(inverter: inverter)
        }
    }
}

/// The reference screen: the pages fill it, the status texts sit in its corners and the
/// ‹ › arrows at its sides, halfway down.
struct MonitorScreen: View {
    let inverter: SolisInverter
    @Binding var page: Int
    /// Points per reference-screen unit.
    let scale: CGFloat
    let onSettings: () -> Void

    private static let pageCount = 2

    var body: some View {
        TabView(selection: $page) {
            PowerFlowView(snapshot: inverter.snapshot, scale: scale).tag(0)
            TodayView(snapshot: inverter.snapshot, scale: scale).tag(1)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(width: ReferenceScreen.width * scale, height: ReferenceScreen.height * scale)
        .overlay { PageArrows(page: $page, pageCount: Self.pageCount, scale: scale) }
        .overlay(alignment: .top) {
            TopCorners(inverter: inverter, scale: scale, onSettings: onSettings)
        }
        .overlay(alignment: .bottom) {
            BottomCorners(snapshot: inverter.snapshot, scale: scale)
        }
    }
}

/// The thin grey ‹ and › at the screen edges, halfway down. Both wrap around.
private struct PageArrows: View {
    @Binding var page: Int
    let pageCount: Int
    let scale: CGFloat

    var body: some View {
        HStack {
            arrow("chevron.compact.left", label: "Previous page", edge: .leading) {
                page = (page + pageCount - 1) % pageCount
            }
            Spacer()
            arrow("chevron.compact.right", label: "Next page", edge: .trailing) {
                page = (page + 1) % pageCount
            }
        }
    }

    private func arrow(_ symbol: String, label: String, edge: HorizontalAlignment,
                       action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut) { action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 46 * scale, weight: .light))
                .foregroundStyle(Palette.chevron)
                .padding(.horizontal, 3 * scale)
                // Small on screen, as in the reference, but easy to tap.
                .frame(width: 36, height: max(44, 90 * scale), alignment: Alignment(horizontal: edge, vertical: .center))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

#Preview {
    ContentView(inverter: .preview())
        .preferredColorScheme(.dark)
}
