#if os(macOS)
import BrickStoreKit
import SwiftUI

/// Settings > Assistants: the MCP server that lets AI assistants on this Mac use BrickStock.
struct MCPSettingsView: View {
    @Environment(MCPService.self) private var service
    @AppStorage(AppSettings.mcpEnabled) private var enabled = false
    @AppStorage(AppSettings.mcpPort) private var port = Int(MCPService.defaultPort)
    @AppStorage(AppSettings.mcpPermissions) private var permissions = AppSettings.defaultMCPPermissions

    var body: some View {
        Form {
            Section {
                Toggle("Allow AI Assistants", isOn: $enabled)
                TextField("Port", value: $port, format: .number.grouping(.never))
                    .disabled(!enabled)
                LabeledContent("Status") { status }
            } footer: {
                Text("Assistants that support the Model Context Protocol (MCP) can connect at this address to search the catalog and work with your inventories. Only apps on this Mac can connect.")
            }

            Section("Assistants Can") {
                permission("Search the catalog and price guides", .catalogRead)
                permission("Read inventories", .documentRead)
                permission("Create, open and import inventories", .documentOpen)
                permission("Edit lots", .documentEdit)
                permission("Save and export files", .documentSave)
            }
            .disabled(!enabled)
        }
        .formStyle(.grouped)
        .onChange(of: enabled) { apply() }
        .onChange(of: permissions) { apply() }
        .onChange(of: port) {
            let valid = min(max(port, AppSettings.validMCPPorts.lowerBound), AppSettings.validMCPPorts.upperBound)
            if valid != port { port = valid } else { apply() }
        }
    }

    @ViewBuilder private var status: some View {
        switch service.state {
        case .stopped:
            Text("Off").foregroundStyle(.secondary)
        case .starting:
            Text("Starting…").foregroundStyle(.secondary)
        case .running:
            if let url = service.url {
                Text(url.absoluteString).textSelection(.enabled)
            }
        case let .failed(message):
            Text(message).foregroundStyle(.orange)
        }
    }

    private func permission(_ title: LocalizedStringKey, _ permission: MCPPermissions) -> some View {
        Toggle(title, isOn: Binding {
            MCPPermissions(rawValue: permissions).contains(permission)
        } set: { isOn in
            var value = MCPPermissions(rawValue: permissions)
            if isOn { value.insert(permission) } else { value.remove(permission) }
            permissions = value.rawValue
        })
    }

    private func apply() {
        AppSettings.applyMCPSettings(to: service)
    }
}
#endif
