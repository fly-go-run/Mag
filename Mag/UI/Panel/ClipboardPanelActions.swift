import Foundation

/// Item-level commands the panel view can trigger; implemented by the coordinator.
struct ClipboardPanelActions {
    var confirmSelection: () -> Void
    var deleteItem: (ClipItem) -> Void
    var togglePin: (ClipItem) -> Void
    var copyPlainText: (ClipItem) -> Void
    var beginRename: (ClipItem) -> Void
    var commitTitle: (ClipItem, String) -> Void
    var movePinned: (ClipItem, _ offset: Int) -> Void
}
