import AppKit
import Spaces

extension AppModel {
    /// Shows the current Space's name, as when you arrive on it.
    func showSpaceName() {
        spaces.refresh(announces: false)
        guard let space = spaces.current else { return NSSound.beep() }
        spaceOverlay.show(spaces.name(for: space), color: spaces.color(for: space), on: space.displayID,
                          position: spaces.position, size: spaces.size, duration: spaces.duration)
    }

    /// For the Preview button: the current name, or an example if Spaces aren't available.
    func previewSpaceName() {
        spaces.refresh(announces: false)
        let space = spaces.current
        spaceOverlay.show(space.map(spaces.name(for:)) ?? "Desktop 1", color: space.flatMap(spaces.color(for:)),
                          on: space?.displayID, position: spaces.position, size: spaces.size, duration: spaces.duration)
    }

    /// Asks for a new name for the Space you're on, in a box over the screen you're using.
    func promptToRenameCurrentSpace() {
        spaces.refresh(announces: false)
        guard let space = spaces.current else { return NSSound.beep() }
        let defaultName = space.number.map { "Desktop \($0)" } ?? spaces.name(for: space)
        spaceRename.show(
            current: spaces.customName(for: space), placeholder: defaultName,
            title: "Rename \(space.number.map { "Desktop \($0)" } ?? "This Full-Screen Space")",
            on: SpaceOverlayController.screen(for: space.displayID)
        ) { [weak self] name in
            guard let self else { return }
            spaces.rename(space, to: name)
            showSpaceName()
        }
    }
}
