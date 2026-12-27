import SwiftTerm
import UIKit

/// Терминал, который прокручивается пальцем как обычный список, хотя программа внутри умеет только колесо мыши
/// и целые строки. Щелчки уходят чуть вперёд пальца, а на экране текст едет по пикселям: пришедшие кадры
/// лежат друг за другом, как лента, и лента идёт за пальцем. Сколько строк дал щелчок, не гадаем, а смотрим
/// по экрану: Claude Code при частых щелчках разгоняется с одной строки до пяти.
final class WheelTerminal: TerminalView {
    private lazy var wheel = UIPanGestureRecognizer(target: self, action: #selector(turn))
    private var link: CADisplayLink?
    private var ticked: CFTimeInterval = 0
    private var held = false
    private var sideways = false
    private var spot = CGPoint.zero
    private var rest: CGFloat = 0

    // Всё в строках; плюс — к старому тексту.
    private var finger: CGFloat = 0   // куда просит палец
    private var speed: CGFloat = 0    // строк (вбок: щелчков) в секунду
    private var forward: CGFloat = 1  // куда крутим
    private var screen = 0            // сколько уже прокрутила программа
    private var asked: [(at: CFTimeInterval, rows: Int)] = [] // щелчки, на которые экран ещё не ответил
    private var burst = 0             // щелчки подряд, без пауз
    private var clicked: CFTimeInterval = 0
    private var delay = 0.05          // от щелчка до кадра

    private struct Frame { let at: Int; let rows: Range<Int>; let layer: CALayer }
    private var tape: [Frame] = []
    private var lines: [String] = []
    private var last: CGImage?
    private lazy var strip: CALayer = {
        let l = CALayer()
        l.masksToBounds = true
        l.zPosition = 1
        return l
    }()

    override func mouseModeChanged(source: Terminal) {
        let on = source.mouseMode != .off
        if wheel.view == nil {
            wheel.maximumNumberOfTouches = 1
            addGestureRecognizer(wheel)
        }
        wheel.isEnabled = on
        panGestureRecognizer.isEnabled = !on // обычная прокрутка, когда программа мышь не берёт
        if !on { finish() }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if link != nil, !held, abs(speed) > 2 { // палец ловит едущий текст, и нажатием это быть не должно
            speed = 0
            for g in gestureRecognizers ?? [] where g is UITapGestureRecognizer && g.isEnabled {
                g.isEnabled = false
                g.isEnabled = true
            }
        }
        super.touchesBegan(touches, with: event)
    }

    private var cell: CGSize {
        let t = getTerminal()
        return CGSize(width: bounds.width / CGFloat(max(1, t.cols)),
                      height: max(1, getOptimalFrameSize().height / CGFloat(max(1, t.rows))))
    }

    // MARK: палец

    @objc private func turn(_ g: UIPanGestureRecognizer) {
        spot = g.location(in: self)
        let v = g.velocity(in: self), d = g.translation(in: self), cell = cell
        switch g.state {
        case .began:
            sideways = abs(v.x) > abs(v.y)
            held = true
            speed = 0
            rest = 0
            g.setTranslation(.zero, in: self)
            if sideways { finish(); held = true } else if link == nil { begin() } else { finger = shown }
            run()
        case .changed:
            g.setTranslation(.zero, in: self)
            if sideways {
                rest += d.x / (cell.width * 2)
            } else {
                finger += d.y / cell.height
                speed = v.y / cell.height
                if d.y != 0 { forward = d.y > 0 ? 1 : -1 }
            }
        case .ended, .cancelled, .failed:
            held = false
            let points = g.state == .ended ? max(-8000, min(8000, sideways ? v.x : v.y)) : 0
            speed = points / (sideways ? cell.width * 2 : cell.height)
        default: break
        }
    }

    private func run() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        ticked = CACurrentMediaTime()
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = min(0.05, now - ticked)
        ticked = now
        if !held { // как у UIScrollView: каждую миллисекунду остаётся 0,998 скорости
            let left = exp(-2.002 * dt), way = speed * (1 - left) / 2.002
            speed *= left
            if sideways { rest += way } else { finger += way }
        }
        if sideways {
            let n = Int(rest)
            rest -= CGFloat(n)
            for _ in 0..<min(abs(n), 10) { click(n > 0 ? 66 : 67) }
            if !held, abs(speed) < 4 { finish() }
            return
        }
        ask(now)
        if !held, abs(speed) < 2 { // доезжаем до целой строки, на которой стоит программа
            speed = 0
            let gap = CGFloat(screen) - finger
            finger += gap * (1 - exp(-14 * dt))
            if abs(gap) < 0.02, asked.isEmpty { return finish() }
        }
        place()
    }

    /// Щёлкает столько, чтобы к приходу кадра под пальцем уже был текст.
    private func ask(_ now: CFTimeInterval) {
        if let first = asked.first, now - first.at > max(0.25, delay * 4) { // экран не сдвинулся: край истории
            asked = []
            finger = max(lowest, min(highest, finger))
            if !held { speed = 0 }
        }
        guard held || speed != 0 else { return }
        let ahead = finger + forward * min(14, 1 + abs(speed) * (delay + 0.02))
        for _ in 0..<4 {
            let coming = CGFloat(screen + asked.reduce(0) { $0 + $1.rows })
            guard (ahead - coming) * forward >= 1 else { return }
            burst = now - clicked < 0.04 ? burst + 1 : 1
            clicked = now
            asked.append((now, Int(forward) * (burst > 9 ? 5 : 1)))
            click(forward > 0 ? 64 : 65)
        }
    }

    private func click(_ button: Int) {
        let t = getTerminal(), cell = cell
        let col = min(t.cols, max(1, Int((spot.x - contentOffset.x) / cell.width) + 1))
        let row = min(t.rows, max(1, Int((spot.y - contentOffset.y) / cell.height) + 1))
        terminalDelegate?.send(source: self, data: Array("\u{1b}[<\(button);\(col);\(row)M".utf8)[...])
    }

    // MARK: лента

    private var lowest: CGFloat { CGFloat(tape.map(\.at).min() ?? screen) }
    private var highest: CGFloat { CGFloat(tape.map(\.at).max() ?? screen) }
    private var shown: CGFloat { max(lowest, min(highest, finger)) }

    private func begin() {
        finger = 0
        screen = 0
        asked = []
        lines = read()
        last = picture()
    }

    private func finish() {
        link?.invalidate()
        link = nil
        held = false
        speed = 0
        asked = []
        lines = []
        last = nil
        drop()
    }

    private func drop() {
        tape = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.sublayers = nil
        strip.removeFromSuperlayer()
        CATransaction.commit()
    }

    /// Программа перерисовала экран целиком. Понимаем, на сколько строк он уехал, и кладём кадр в ленту.
    func arrived() {
        guard link != nil, !sideways, !lines.isEmpty, !getTerminal().synchronizedOutputActive else { return }
        let fresh = read()
        guard fresh != lines else { return }
        guard fresh.count == lines.count else { return finish() } // экран сменил размер
        let old = lines, before = last
        lines = fresh
        last = picture()
        guard let (by, rows) = Self.shift(old, fresh, asked.first.map { $0.rows > 0 } ?? (forward > 0)) else {
            if zip(old, fresh).filter({ $0 != $1 }).count > 2 { // экран стал другим: лента больше не подходит
                drop()
                finger = CGFloat(screen)
                asked = []
            } else if let top = tape.last {
                put(top.at, top.rows, last) // мелочь вроде часов
            }
            return
        }
        if let first = asked.first { delay = delay * 0.8 + min(0.3, CACurrentMediaTime() - first.at) * 0.2 }
        var left = abs(by)
        while left > 0, let first = asked.first {
            left -= abs(first.rows)
            asked.removeFirst()
        }
        if tape.isEmpty { put(screen, rows, before) }
        screen += by
        put(screen, rows, last)
        place()
    }

    private func put(_ at: Int, _ rows: Range<Int>, _ image: CGImage?) {
        guard let image else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true) // иначе новый кадр проявляется постепенно и текст двоится
        defer { CATransaction.commit() }
        let n = CGFloat(image.height) / (cell.height * CGFloat(image.width) / bounds.width) // строк в снимке
        let l = CALayer()
        l.contents = image
        l.contentsRect = CGRect(x: 0, y: CGFloat(rows.lowerBound) / n, width: 1, height: CGFloat(rows.count) / n)
        for f in tape where f.at == at { f.layer.removeFromSuperlayer() }
        tape.removeAll { $0.at == at }
        tape.append(Frame(at: at, rows: rows, layer: l))
        strip.addSublayer(l)
        // Кадр не нужен, если соседи по обе стороны и без него смыкаются или если он ушёл далеко.
        let order = tape.sorted { $0.at < $1.at }
        for (i, f) in order.enumerated() where f.at != at {
            let spare = i > 0 && i < order.count - 1 && order[i + 1].at - order[i - 1].at < rows.count
            if spare || abs(CGFloat(f.at) - finger) > CGFloat(rows.count * 2) {
                f.layer.removeFromSuperlayer()
                tape.removeAll { $0.at == f.at }
                break
            }
        }
    }

    private func place() {
        guard let top = tape.last else { return }
        let h = cell.height, s = shown
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if strip.superlayer == nil { layer.addSublayer(strip) }
        strip.frame = CGRect(x: contentOffset.x, y: contentOffset.y + CGFloat(top.rows.lowerBound) * h,
                               width: bounds.width, height: CGFloat(top.rows.count) * h)
        for f in tape {
            let y = (CGFloat(f.rows.lowerBound - top.rows.lowerBound) + s - CGFloat(f.at)) * h
            let px = contentScaleFactor
            f.layer.frame = CGRect(x: 0, y: (y * px).rounded() / px, width: bounds.width, height: CGFloat(f.rows.count) * h)
        }
        CATransaction.commit()
    }

    private func read() -> [String] {
        let t = getTerminal()
        return (0..<t.rows).map { t.getLine(row: $0)?.translateToString(trimRight: true) ?? "" }
    }

    private func picture() -> CGImage? {
        let f = UIGraphicsImageRendererFormat()
        f.scale = contentScaleFactor
        f.opaque = true
        f.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: bounds, format: f).image { c in
            nativeBackgroundColor.setFill()
            c.fill(bounds)
            draw(bounds)
        }.cgImage
    }

    /// На сколько строк уехал текст и какая часть экрана ехала. Шапка и поле ввода стоят на месте.
    static func shift(_ old: [String], _ new: [String], _ up: Bool) -> (Int, Range<Int>)? {
        guard old.count == new.count else { return nil }
        let n = new.count
        let changed = new.indices.filter { new[$0] != old[$0] && !new[$0].isEmpty }
        guard changed.count > 1 else { return nil }
        var best = (score: 1, by: 0, run: 0..<0)
        for way in up ? [1, -1] : [-1, 1] {
            for k in 1..<n {
                let by = k * way
                var start: Int?, score = 0
                for r in 0...n {
                    if r < n, old.indices.contains(r - by), new[r] == old[r - by] {
                        if start == nil { start = r; score = 0 }
                        if new[r] != old[r], !new[r].isEmpty { score += 1 }
                    } else if let s = start {
                        if score > best.score { best = (score, by, s..<r) }
                        start = nil
                    }
                }
            }
        }
        // Новые строки с края совпасть не могут; из остальных изменившихся должна сойтись хотя бы половина.
        guard best.by != 0, best.score * 2 >= changed.count - abs(best.by) else { return nil }
        let run = best.run
        return (best.by, best.by > 0 ? max(0, run.lowerBound - best.by)..<run.upperBound
                                     : run.lowerBound..<min(n, run.upperBound - best.by))
    }
}
