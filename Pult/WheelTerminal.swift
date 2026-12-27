import SwiftTerm
import UIKit

/// Терминал, где палец крутит колесо мыши: вверх и вниз по истории, вбок по широким таблицам и коду.
/// Сама SwiftTerm в этом режиме шлёт движение с зажатой кнопкой, то есть выделение.
final class WheelTerminal: TerminalView {
    private lazy var wheel = UIPanGestureRecognizer(target: self, action: #selector(turn))
    private var rest: CGFloat = 0
    /// Сколько строк экран ещё должен пальцу.
    private var owed: CGFloat = 0
    private var place = (col: 1, row: 1)
    private var pacer: Task<Void, Never>?
    private var streak = 0
    private var clicked = ContinuousClock.now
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
            rest = 0
            owed = 0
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
        place = (min(t.cols, max(1, Int((at.x - contentOffset.x) / cell.width) + 1)),
                 min(t.rows, max(1, Int((at.y - contentOffset.y) / cell.height) + 1)))
        if sideways {
            rest += points / (cell.width * 2)
            let clicks = Int(rest)
            rest -= CGFloat(clicks)
            for _ in 0..<min(abs(clicks), 10) { click(clicks > 0 ? 66 : 67) }
        } else {
            let rows = points / cell.height
            if rows * owed < 0 { owed = 0 } // палец повернул: старый долг не догоняем
            owed += rows
            if pacer == nil { pacer = Task { [weak self] in await self?.pace() } }
        }
    }

    /// Claude Code (замер, версия 2.1) сдвигает по строке на щелчок, но с девятого подряд чаще 30 мс разгоняется
    /// до пяти с лишним. За пальцем идём сериями по восемь с паузой, а разгон берём только для дальнего взмаха.
    private func pace() async {
        while abs(owed) >= 1, !Task.isCancelled {
            if clicked.duration(to: .now) > .milliseconds(40) { streak = 0 }
            if streak >= 8, abs(owed) < 30 {
                try? await Task.sleep(for: .milliseconds(42))
                continue
            }
            let rows = min(streak < 9 ? 1.1 : 5.5, abs(owed))
            click(owed > 0 ? 64 : 65)
            owed -= owed > 0 ? rows : -rows
            streak += 1
            clicked = .now
            try? await Task.sleep(for: .milliseconds(16))
        }
        pacer = nil
    }

    private func click(_ button: Int) {
        terminalDelegate?.send(source: self, data: Array("\u{1b}[<\(button);\(place.col);\(place.row)M".utf8)[...])
    }
}
