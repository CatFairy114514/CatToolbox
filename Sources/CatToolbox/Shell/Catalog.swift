import ToolboxKit

/// The only host-side registration point for production modules.
extension Host {
    static var registrations: [ToolRegistration] {
        [
            ToolRegistration(ClipboardTool.info) { ClipboardTool(context: $0) },
            ToolRegistration(CampusTool.info) { CampusTool(context: $0) },
        ]
    }
}
