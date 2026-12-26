import ToolboxKit
import UUDisplay

/// The only host-side registration point for production modules.
extension Host {
    static var registrations: [ToolRegistration] {
        [
            ToolRegistration(ClipboardTool.info) { ClipboardTool(context: $0) },
            ToolRegistration(CampusTool.info) { CampusTool(context: $0) },
            ToolRegistration(NetworkTool.info) { NetworkTool(context: $0) },
            ToolRegistration(AwakeTool.info) { AwakeTool(context: $0, displayMonitor: UUDisplayMonitor()) },
            ToolRegistration(ResourceWatchTool.info) { ResourceWatchTool(context: $0) },
            ToolRegistration(SceneTool.info) { SceneTool(context: $0) },
        ]
    }
}
