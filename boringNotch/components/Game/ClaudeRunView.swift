//
//  ClaudeRunView.swift
//  boringNotch
//
//  "Claude Run": a tiny endless runner in the open notch. The Claude Code mascot runs along,
//  click (or press space / up) to jump over the bugs. It speeds up the longer you survive.
//
//  The game only animates while it is being played; it pauses when the tab is left.
//

import SwiftUI

// MARK: - Game state

@MainActor
final class ClaudeRunGame: ObservableObject {
    enum State { case ready, playing, paused, over }

    /// Only the state is published: the per-frame physics below never triggers a SwiftUI update.
    @Published private(set) var state: State = .ready

    // World (points). Ground is at y = 0, up is positive.
    struct Bug {
        var x: CGFloat
        var stacked: Bool   // two bugs on top of each other: a taller jump
        var flying: Bool    // hovers above the ground: run under it or jump over
        var width: CGFloat { 14 }
        var height: CGFloat { stacked ? 22 : 10 }
        var bottom: CGFloat { flying ? 30 : 0 }
    }

    nonisolated static let playerX: CGFloat = 56
    nonisolated static let playerSize = CGSize(width: 32, height: 26)  // 16 x 13 sprite at 2 pt pixels

    private(set) var playerY: CGFloat = 0
    private var velocity: CGFloat = 0
    private(set) var bugs: [Bug] = []
    private(set) var speed: CGFloat = 170
    private(set) var distance: CGFloat = 0
    private var nextSpawn: CGFloat = 260
    private var lastTime: Double?
    private(set) var gameOverAt: Double = 0
    var worldWidth: CGFloat = 560

    private let gravity: CGFloat = 1250
    private let jumpVelocity: CGFloat = 400

    @Published private(set) var best: Int = UserDefaults.standard.integer(forKey: "claudeRunBest")

    var score: Int { Int(distance / 10) }
    var onGround: Bool { playerY <= 0.01 }

    // MARK: Input

    func tap() {
        switch state {
        case .ready, .over:
            restart()
        case .paused:
            lastTime = nil
            state = .playing
        case .playing:
            jump()
        }
    }

    func jump() {
        guard state == .playing, onGround else { return }
        velocity = jumpVelocity
    }

    func pause() {
        if state == .playing { state = .paused }
    }

    private func restart() {
        playerY = 0
        velocity = 0
        bugs = []
        speed = 170
        distance = 0
        nextSpawn = 220
        lastTime = nil
        state = .playing
    }

    // MARK: Simulation

    /// Everything the renderer needs for one frame (a value, so drawing never touches the game).
    struct Frame {
        var state: State
        var score: Int
        var best: Int
        var distance: CGFloat
        var bugs: [Bug]
        var playerY: CGFloat
        var onGround: Bool
        var gameOverAt: Double
    }

    func advance(to time: Double, width: CGFloat) -> Frame {
        worldWidth = width
        step(to: time)
        return Frame(
            state: state, score: score, best: best, distance: distance, bugs: bugs,
            playerY: playerY, onGround: onGround, gameOverAt: gameOverAt)
    }

    private func step(to time: Double) {
        guard state == .playing else { lastTime = nil; return }
        let dt = CGFloat(min(1.0 / 30, time - (lastTime ?? time)))
        lastTime = time
        guard dt > 0 else { return }

        // Player
        velocity -= gravity * dt
        playerY = max(0, playerY + velocity * dt)
        if playerY == 0 { velocity = 0 }

        // World
        speed = min(430, speed + 7 * dt)
        let dx = speed * dt
        distance += dx
        for i in bugs.indices { bugs[i].x -= dx }
        bugs.removeAll { $0.x < -30 }

        nextSpawn -= dx
        if nextSpawn <= 0 {
            let late = distance > 1500
            let roll = Double.random(in: 0..<1)
            bugs.append(Bug(
                x: worldWidth + 20,
                stacked: late && roll < 0.25,
                flying: late && roll > 0.8))
            // Gaps grow with speed so every pattern stays jumpable.
            nextSpawn = CGFloat.random(in: 0.9...1.9) * speed * 1.05
        }

        // Collision (slightly forgiving hitboxes)
        let px0 = Self.playerX + 5, px1 = Self.playerX + Self.playerSize.width - 5
        let py0 = playerY + 1, py1 = playerY + Self.playerSize.height - 6
        for bug in bugs {
            let bx0 = bug.x + 2, bx1 = bug.x + bug.width - 2
            let by0 = bug.bottom, by1 = bug.bottom + bug.height - 1
            if px1 > bx0 && px0 < bx1 && py1 > by0 && py0 < by1 {
                gameOver(at: time)
                return
            }
        }
    }

    private func gameOver(at time: Double) {
        gameOverAt = time
        state = .over
        if score > best {
            if best > 0 { MascotProgress.shared.award(3) }  // beat the old record
            best = score
            UserDefaults.standard.set(best, forKey: "claudeRunBest")
        }
    }
}

// MARK: - View

struct ClaudeRunView: View {
    @StateObject private var game = ClaudeRunGame()
    @FocusState private var focused: Bool

    /// Lets the notch window take key focus so space / up arrow reach the game.
    private var keyboard: some View { AcceptsNotchKeyboard().frame(width: 0, height: 0) }

    var body: some View {
        StatsCard {
            GeometryReader { geo in
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: game.state != .playing)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let frame = game.advance(to: t, width: geo.size.width)
                    Canvas { ctx, size in
                        ClaudeRunRenderer.draw(&ctx, size: size, frame: frame, time: t)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { game.tap() }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.space, .upArrow]) { _ in
            game.tap()
            return .handled
        }
        .onAppear { focused = true }
        .onDisappear { game.pause() }
        .background(keyboard)
    }
}

// MARK: - Drawing

private enum ClaudeRunRenderer {
    static let bugGreen = Color(red: 0.42, green: 0.85, blue: 0.45)
    static let bugRed = Color(red: 1.0, green: 0.42, blue: 0.38)
    static let ink = Color(red: 0.03, green: 0.035, blue: 0.04)

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, frame game: ClaudeRunGame.Frame, time t: Double) {
        let groundY = size.height - 12  // screen y of the ground line

        // Score
        let scoreText = Text("\(game.score)")
            .font(.system(size: 13, weight: .bold, design: .monospaced))
            .foregroundColor(.white)
        ctx.draw(scoreText, at: CGPoint(x: size.width - 6, y: 8), anchor: .topTrailing)
        let bestText = Text("BEST \(game.best)")
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundColor(.gray)
        ctx.draw(bestText, at: CGPoint(x: size.width - 6, y: 25), anchor: .topTrailing)

        // Ground: a line plus pebbles scrolling with the distance travelled
        ctx.fill(Path(CGRect(x: 0, y: groundY, width: size.width, height: 1)), with: .color(.white.opacity(0.25)))
        let spacing: CGFloat = 23
        let offset = game.distance.truncatingRemainder(dividingBy: spacing)
        var x = -offset
        var i = Int(game.distance / spacing)
        while x < size.width {
            let w: CGFloat = i % 3 == 0 ? 4 : 2
            ctx.fill(Path(CGRect(x: x, y: groundY + 4 + CGFloat(i % 2) * 3, width: w, height: 1)),
                     with: .color(.white.opacity(0.18)))
            x += spacing
            i += 1
        }

        // Bugs
        for bug in game.bugs {
            let count = bug.stacked ? 2 : 1
            for n in 0..<count {
                let bottom = groundY - bug.bottom - CGFloat(n) * 11
                drawBug(&ctx, x: bug.x, bottom: bottom, flying: bug.flying, t: t)
            }
        }

        // Player
        let mood: MascotMood
        switch game.state {
        case .over: mood = .dizzy
        case .playing: mood = game.onGround ? .running : .celebrating
        case .ready, .paused: mood = .idle
        }
        let p = ClaudeRunGame.playerSize
        let rect = CGRect(x: ClaudeRunGame.playerX, y: groundY - game.playerY - p.height, width: p.width, height: p.height)
        ctx.drawLayer { layer in
            layer.translateBy(x: rect.minX, y: rect.minY)
            MascotRenderer.draw(&layer, rect.size, mood, game.state == .over ? game.gameOverAt : t, look: nil,
                                 hat: MascotHat.current(for: Date()))
        }

        // Messages
        let message: String?
        let detail: String?
        switch game.state {
        case .ready:
            message = "Claude Run"
            detail = "Click or press space to jump over the bugs"
        case .paused:
            message = "Paused"
            detail = "Click to keep running"
        case .over:
            message = "A bug got you!"
            detail = game.score >= game.best && game.score > 0
                ? "New best: \(game.score)  ·  click to try again"
                : "Score \(game.score)  ·  click to try again"
        case .playing:
            message = nil
            detail = nil
        }
        if let message {
            ctx.draw(Text(message).font(.system(size: 17, weight: .bold)).foregroundColor(.white),
                     at: CGPoint(x: size.width / 2 + 30, y: size.height / 2 - 18))
        }
        if let detail {
            ctx.draw(Text(detail).font(.system(size: 11, weight: .medium)).foregroundColor(.gray),
                     at: CGPoint(x: size.width / 2 + 30, y: size.height / 2 + 2))
        }
    }

    /// A 7 x 5 pixel bug (2 pt pixels): body, head, antennae and wiggling legs.
    private static func drawBug(_ ctx: inout GraphicsContext, x: CGFloat, bottom: CGFloat, flying: Bool, t: Double) {
        let u: CGFloat = 2
        let top = bottom - 5 * u
        let color = flying ? bugRed : bugGreen
        func px(_ c: CGFloat, _ r: CGFloat, _ w: CGFloat = 1, _ h: CGFloat = 1, _ col: Color) {
            ctx.fill(Path(CGRect(x: x + c * u, y: top + r * u, width: w * u, height: h * u)), with: .color(col))
        }
        let wiggle = Int(t * 10) % 2 == 0
        px(0, 0, 1, 1, color)          // antennae
        px(3, 0, 1, 1, color)
        px(0, 1, 4, 2, color)          // head
        px(0.5, 1.5, 1, 1, ink)        // eye
        px(2, 2, 5, 2, color)          // body
        if flying {
            px(3, wiggle ? 0 : 1, 3, 1, .white.opacity(0.7))  // flapping wing
        } else {
            px(wiggle ? 2 : 3, 4, 1, 1, color)  // legs
            px(wiggle ? 5 : 6, 4, 1, 1, color)
        }
    }
}
