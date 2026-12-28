import CoreGraphics
import Foundation

// Real mouse and key events of the system: clicker click X Y | drag X Y X Y | key CODE
let words = CommandLine.arguments
let source = CGEventSource(stateID: .hidSystemState)
func mouse(_ type: CGEventType, _ x: Double, _ y: Double) {
  CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?
    .post(tap: .cghidEventTap)
  usleep(60_000)
}
let numbers = words.dropFirst(2).compactMap(Double.init)
switch words[1] {
case "click":
  mouse(.mouseMoved, numbers[0], numbers[1])
  mouse(.leftMouseDown, numbers[0], numbers[1])
  mouse(.leftMouseUp, numbers[0], numbers[1])
case "drag":
  mouse(.mouseMoved, numbers[0], numbers[1])
  mouse(.leftMouseDown, numbers[0], numbers[1])
  for step in 1...8 {
    let part = Double(step) / 8
    mouse(.leftMouseDragged, numbers[0] + (numbers[2] - numbers[0]) * part, numbers[1] + (numbers[3] - numbers[1]) * part)
  }
  mouse(.leftMouseUp, numbers[2], numbers[3])
case "key":
  for down in [true, false] {
    CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(numbers[0]), keyDown: down)?.post(tap: .cghidEventTap)
    usleep(60_000)
  }
default: exit(2)
}
