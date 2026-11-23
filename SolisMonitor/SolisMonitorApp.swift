//
//  SolisMonitorApp.swift
//  SolisMonitor
//

import SwiftUI

@main
struct SolisMonitorApp: App {
    @State private var inverter = SolisInverter()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(inverter: inverter)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard !Self.isRunningUnitTests else { return }
            // Poll only while the app is on screen.
            switch phase {
            case .active: inverter.start()
            case .background: inverter.stop()
            default: break
            }
        }
    }

    /// Unit tests launch the app as their host; it shouldn't start polling then.
    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}
