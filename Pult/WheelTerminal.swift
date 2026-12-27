import SwiftTerm
import UIKit

/// Терминал, где палец крутит колесо мыши: вверх и вниз по истории, вбок по широким таблицам и коду.
/// Сама SwiftTerm в этом режиме шлёт движение с зажатой кнопкой, то есть выделение.
final class WheelTerminal: TerminalView {
    private lazy var wheel = UIPanGestureRecognizer(target: self, action: #selector(turn))
    private var rest = CGPoint.zero
    private var sideways = false
    private var glide: Task<Void, Never>?

    override func mouseModeChanged(source: Terminal) {
        let on = source.mouseMode != .off
        if wheel.view == nil {
            wheel.maximumNumberOfTouches = 1
            addGestureRecognizer(wheel)
        }
        wheel.isEnabled = on
        panGestureRecognizer.isEnabled = !on // обычная прокрутка, когда программа мышь не берёт
        if !on { glide?.cancel() }
    }

    @objc private func turn(_ g: UIPanGestureRecognizer) {
        let at = g.location(in: self)
        switch g.state {
        case .began:
            glide?.cancel()
            rest = .zero
            let v = g.velocity(in: self)
            sideways = abs(v.x) > abs(v.y)
        case .changed:
            let d = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            move(sideways ? d.x : d.y, at)
        case .ended:
            var speed = sideways ? g.velocity(in: self).x : g.velocity(in: self).y
            glide = Task { [weak self] in
                while abs(speed) > 60, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(16))
                    guard !Task.isCancelled else { return }
                    self?.move(speed * 0.016, at)
                    speed *= 0.94
                }
            }
        default: break
        }
    }

    private func move(_ points: CGFloat, _ at: CGPoint) {
        let t = getTerminal()
        guard t.cols > 0, t.rows > 0 else { return }
        let cell = CGSize(width: bounds.width / CGFloat(t.cols), height: bounds.height / CGFloat(t.rows))
        // программы сдвигают строк на три за один щелчок колеса
        let step = sideways ? cell.width * 2 : cell.height * 3
        var clicks = 0
        if sideways {
            rest.x += points; clicks = Int(rest.x / step); rest.x -= CGFloat(clicks) * step
        } else {
            rest.y += points; clicks = Int(rest.y / step); rest.y -= CGFloat(clicks) * step
        }
        guard clicks != 0 else { return }
        let col = min(t.cols, max(1, Int((at.x - contentOffset.x) / cell.width) + 1))
        let row = min(t.rows, max(1, Int((at.y - contentOffset.y) / cell.height) + 1))
        let button = sideways ? (clicks > 0 ? 66 : 67) : (clicks > 0 ? 64 : 65)
        let event = Array("\u{1b}[<\(button);\(col);\(row)M".utf8)
        for _ in 0..<min(abs(clicks), 10) { terminalDelegate?.send(source: self, data: event[...]) }
    }
}
