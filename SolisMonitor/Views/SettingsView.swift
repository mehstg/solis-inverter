//
//  SettingsView.swift
//  SolisMonitor
//

import SwiftUI

struct SettingsView: View {
    let inverter: SolisInverter

    @Environment(\.dismiss) private var dismiss
    @State private var host: String
    @State private var port: Int
    @State private var unitID: Int
    @State private var pollInterval: Double
    @State private var demoMode: Bool

    init(inverter: SolisInverter) {
        self.inverter = inverter
        let settings = inverter.settings
        _host = State(initialValue: settings.host)
        _port = State(initialValue: Int(settings.port))
        _unitID = State(initialValue: Int(settings.unitID))
        _pollInterval = State(initialValue: settings.pollInterval)
        _demoMode = State(initialValue: settings.demoMode)
    }

    private var trimmedHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var portIsValid: Bool { (1...65535).contains(port) }
    private var unitIsValid: Bool { (0...255).contains(unitID) }
    private var hostIsValid: Bool { !trimmedHost.isEmpty }
    private var canSave: Bool { portIsValid && unitIsValid && (hostIsValid || demoMode) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Address") {
                        TextField("192.168.1.50", text: $host)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Port") {
                        TextField("502", value: $port, format: .number.grouping(.never))
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Unit ID") {
                        TextField("1", value: $unitID, format: .number.grouping(.never))
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Modbus TCP")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if !hostIsValid && !demoMode { Text("Enter the datalogger's IP address.").foregroundStyle(Palette.error) }
                        if !portIsValid { Text("Port must be 1–65535.").foregroundStyle(Palette.error) }
                        if !unitIsValid { Text("Unit ID must be 0–255.").foregroundStyle(Palette.error) }
                        Text("The S2-WL-ST datalogger or RS485 gateway on your network. Port 502 and unit ID 1 are the usual defaults.")
                    }
                }

                Section("Polling") {
                    Stepper(value: $pollInterval, in: InverterSettings.pollIntervalRange, step: 1) {
                        LabeledContent("Every", value: "\(Int(pollInterval)) s")
                    }
                }

                Section {
                    Toggle("Demo mode", isOn: $demoMode)
                } footer: {
                    Text("Shows simulated data and doesn't contact the inverter.")
                }

                Section("Connection") {
                    LabeledContent("Status", value: inverter.linkState.shortDescription.capitalizedFirst)
                    LabeledContent("Registers", value: RegisterMap.readBlocks.map(\.description).joined(separator: ", "))
                    LabeledContent("Access", value: "Read-only (FC 04)")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    private func save() {
        var settings = inverter.settings
        settings.host = trimmedHost
        settings.port = UInt16(port)
        settings.unitID = UInt8(unitID)
        settings.pollInterval = pollInterval.clamped(to: InverterSettings.pollIntervalRange)
        settings.demoMode = demoMode
        inverter.apply(settings)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

#Preview {
    SettingsView(inverter: .preview())
        .preferredColorScheme(.dark)
}
