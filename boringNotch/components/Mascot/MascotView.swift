//
//  MascotView.swift
//  boringNotch
//
//  The notch mascot: the Claude Code pixel critter, drawn as a 16 x 13 grid of square pixels.
//  `MascotCanvas` is a pure function of (mood, time); `NotchMascotView` wires it to live data.
//

import AppKit
import Defaults
import SwiftUI

// MARK: - Live view used in the notch

struct NotchMascotView: View {
    @ObservedObject private var model = NotchMascotModel.shared
    @ObservedObject private var progress = MascotProgress.shared
    /// Height of the slot the mascot lives in. The sprite is 1.25x wider than tall.
    let size: CGFloat

    var body: some View {
        MascotCanvas(mood: model.mood, size: size)
            .frame(width: size * 1.25, height: size)
            .frame(width: size)  // layout slot stays square; sprite overflows by a few points
            .help("\(helpText)  ·  \(progress.progressText)")
    }

    private var helpText: String {
        switch model.mood {
        case .idle: return "Hanging out"
        case .sleeping: return "Zzz…"
        case .working: return "Claude is working"
        case .celebrating: return "Claude finished!"
        case .sweating: return "CPU is working hard"
        case .tired: return "Battery is low"
        case .charged: return "Yum, power!"
        case .focusing: return "Focusing…"
        case .running: return "Running!"
        case .waving: return "Welcome back!"
        case .grooving: return "Nice headphones!"
        case .proud: return "Fully charged!"
        case .tickled: return "Hehe, that tickles!"
        case .loud: return "Too loud!"
        case .shush: return "Shhh…"
        case .stuffed: return "So full… context is almost used up"
        case .needsYou: return "Claude needs you (permission or an answer)"
        case .meetingSoon: return "Starting soon: \(model.upcomingMeeting?.title ?? "a meeting")"
        case .levelUp: return "Level up!"
        case .dizzy: return "Ouch, a bug!"
        }
    }
}

// MARK: - Drawing

struct MascotCanvas: View {
    let mood: MascotMood
    let size: CGFloat
    /// Fixed time for deterministic rendering (previews / tests). `nil` = live clock.
    var fixedTime: Double?
    /// Fixed eye direction for previews / tests (`nil` = wander on their own).
    var fixedLook: CGPoint?
    /// Hat for previews / tests.
    var fixedHat: MascotHat?
    var fixedDaypart: MascotDaypart?
    var fixedLevel: Int = 1

    var body: some View {
        Group {
            if let fixedTime {
                Canvas { context, canvasSize in
                    MascotRenderer.draw(
                        &context, canvasSize, mood, fixedTime, look: fixedLook, hat: fixedHat, daypart: fixedDaypart,
                        level: fixedLevel)
                }
            } else {
                TimelineView(.animation(minimumInterval: mood.frameInterval)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let look = CursorWatcher.shared.look(at: t)
                    // Tickling wins over the quiet moods (and a low battery), not over real events.
                    let shown: MascotMood =
                        CursorWatcher.shared.isTickled(at: t) && (!mood.needsAttention || mood == .tired)
                        ? .tickled : mood
                    let hat = MascotHat.current(for: timeline.date)
                    let daypart = MascotDaypart.current(for: timeline.date)
                    let rain = WeatherManager.shared.isRaining
                    let level = MascotProgress.shared.level
                    Canvas { context, canvasSize in
                        MascotRenderer.draw(
                            &context, canvasSize, shown, t, look: look, hat: hat, daypart: daypart, raining: rain,
                            level: level)
                    }
                }
            }
        }
        .frame(width: size * 1.25, height: size)
    }
}

/// Sprite layout (grid units, origin top-left, 16 columns x 13 rows):
///
///     rows 0-2   free space for effects (zzz, sparkles, thought dots)
///     rows 3-10  body   (cols 2-13)
///     rows 7-8   arms   (cols 0-1 and 14-15)
///     rows 5-6   eyes   (cols 4 and 11)
///     rows 11-12 legs   (cols 3, 5, 10, 12)
enum MascotRenderer {
    static let cols = 16.0
    static let rows = 13.0

    static let orange = Color(red: 0.80, green: 0.49, blue: 0.37)
    static let orangeHot = Color(red: 0.90, green: 0.40, blue: 0.30)
    static let orangeTired = Color(red: 0.58, green: 0.46, blue: 0.42)
    static let ink = Color(red: 0.03, green: 0.035, blue: 0.04)
    static let gold = Color(red: 1.0, green: 0.84, blue: 0.35)
    static let drop = Color(red: 0.55, green: 0.80, blue: 1.0)

    private enum Eyes { case open, down, wide, blink, closed, happy, half, cross }

    /// `look`: where the eyes point, x and y in -1...1 (`nil` = nobody around, look about on its own).
    static func draw(
        _ ctx: inout GraphicsContext, _ canvas: CGSize, _ mood: MascotMood, _ t: Double, look: CGPoint?,
        hat: MascotHat? = nil, daypart: MascotDaypart? = nil, raining: Bool = false, level: Int = 1
    ) {
        // Pixel size snapped to half points so edges stay crisp on Retina screens.
        let u = max(0.5, (min(canvas.width / cols, canvas.height / rows) * 2).rounded(.down) / 2)
        let originX = ((canvas.width - cols * u) / 2 * 2).rounded() / 2
        let originY = ((canvas.height - rows * u) / 2 * 2).rounded() / 2

        func px(_ c: Double, _ r: Double, _ w: Double, _ h: Double, _ color: Color, _ alpha: Double = 1) {
            ctx.fill(
                Path(CGRect(x: originX + c * u, y: originY + r * u, width: w * u, height: h * u)),
                with: .color(color.opacity(alpha)))
        }

        // ----- Per-mood pose -----
        var dx = 0.0, dy = 0.0
        var squash = false
        var leftArm = 7.0, rightArm = 7.0
        var eyes = Eyes.open
        var eyeShift = 0.0
        var eyeLift = 0.0  // + = look down
        var bodyColor = orange
        var shortLegs: [Double] = []  // legs lifted mid-stride
        var raisedArm: Double?  // waving hand column (right arm raised)
        var headphones = false
        var blush = false
        var mug = false
        var puffed = false
        var yawning = false

        switch mood {
        case .idle:
            squash = Int(t / 1.1) % 2 == 1
            if daypart == .morning { mug = true }
            // late at night: a big yawn every 8 seconds
            if daypart == .lateNight, t.truncatingRemainder(dividingBy: 8) > 6.6 { yawning = true }
            if let look {
                eyeShift = Double(look.x).rounded()
                eyeLift = Double(look.y) > 0.5 ? 1 : 0
            } else {
                eyeShift = [0, -1, 0, 1][Int(t / 2.3) % 4]
            }
            if t.truncatingRemainder(dividingBy: 3.7) > 3.55 { eyes = .blink }
        case .sleeping:
            squash = Int(t / 1.8) % 2 == 1
            eyes = .closed
        case .working:
            eyes = .down
            eyeShift = Double(Int(t * 1.5) % 3 - 1)
            let typing = Int(t * 7) % 2 == 0
            leftArm = typing ? 7 : 8
            rightArm = typing ? 8 : 7
        case .celebrating:
            dy = -[0.0, 1, 2, 3, 2, 1][Int(t * 6) % 6]
            eyes = .happy
            leftArm = 5
            rightArm = 5
        case .sweating:
            dx = Int(t * 14) % 2 == 0 ? 0 : 1
            eyes = .wide
            bodyColor = orangeHot
        case .focusing:
            // reading a book: eyes on the page, a blink now and then
            eyes = .down
            eyeShift = Int(t / 1.6) % 2 == 0 ? -1 : 0
            leftArm = 8
            rightArm = 8
            if t.truncatingRemainder(dividingBy: 4.1) > 3.95 { eyes = .blink }
        case .charged:
            dy = -[0.0, 1, 0, 1][Int(t * 5) % 4]
            eyes = .happy
            leftArm = 6
            rightArm = 6
        case .running:
            eyeShift = 1  // looking ahead
            let stride = Int(t * 12) % 2 == 0
            shortLegs = stride ? [3, 10] : [5, 12]
            leftArm = stride ? 6 : 8
            rightArm = stride ? 8 : 6
        case .waving:
            eyes = .happy
            raisedArm = Int(t * 4) % 2 == 0 ? 15 : 14  // hand column, swinging
        case .grooving:
            headphones = true
            let beat = Int(t * 4) % 4
            dy = beat == 1 || beat == 3 ? 1 : 0
            eyes = .closed
            leftArm = beat < 2 ? 7 : 8
            rightArm = beat < 2 ? 8 : 7
        case .tickled:
            // giggling: wiggle side to side, squeeze, rosy cheeks
            dx = Int(t * 12) % 2 == 0 ? 0 : 1
            squash = Int(t * 6) % 2 == 0
            eyes = .happy
            blush = true
            leftArm = Int(t * 8) % 2 == 0 ? 6 : 8
            rightArm = Int(t * 8) % 2 == 0 ? 8 : 6
        case .loud:
            // startled, hands over its ears, shaking
            dx = Int(t * 16) % 2 == 0 ? 0 : 1
            eyes = .wide
            leftArm = 4
            rightArm = 4
        case .shush:
            eyes = .closed
            leftArm = 8
            rightArm = 8
        case .levelUp:
            // big victory hops, both arms up
            dy = -[0.0, 2, 3, 2, 0, 0][Int(t * 6) % 6]
            eyes = .happy
            leftArm = 4
            rightArm = 4
        case .meetingSoon:
            // pointing at its wrist watch, a little impatient hop
            eyes = .wide
            dy = Int(t * 2) % 2 == 0 ? 0 : -1
            leftArm = 6
        case .needsYou:
            // "pick me!": hand stretched up high, bouncing on its toes
            eyes = Int(t / 2.5) % 6 == 5 ? .blink : .wide
            dy = Int(t * 3) % 2 == 0 ? 0 : -1
            raisedArm = 15
        case .stuffed:
            // ate too many tokens: round belly, droopy eyes, slow wobble
            puffed = true
            eyes = .half
            squash = Int(t / 0.9) % 2 == 0
            leftArm = 8
            rightArm = 8
        case .proud:
            dy = -[0.0, 0, 1, 0][Int(t * 3) % 4]
            eyes = .happy
            leftArm = 5
            rightArm = 5
        case .dizzy:
            squash = true
            eyes = .cross
            leftArm = 9
            rightArm = 9
        case .tired:
            squash = Int(t / 2.2) % 2 == 1
            if let look { eyeShift = Double(look.x).rounded() }
            eyes = .half
            leftArm = 9  // arms hang low
            rightArm = 9
            bodyColor = orangeTired
        }

        let top = 3.0 + dy
        let bodyTop = top + (squash ? 1 : 0)

        // ----- Body, arms, legs -----
        px(2 + dx, bodyTop, 12, (top + 8) - bodyTop, bodyColor)
        if puffed {
            // belly bulging out on both sides and below
            px(1 + dx, bodyTop + 3, 14, 4, bodyColor)
            px(3 + dx, top + 8, 10, 1, bodyColor)
        }
        px(0 + dx, leftArm + dy, 2, 2, bodyColor)
        if let raisedArm {
            px(14 + dx, 6 + dy, 1, 2, bodyColor)          // shoulder
            px(15 + dx, 4 + dy, 1, 2, bodyColor)          // forearm, raised
            px(raisedArm + dx, 1.5 + dy, 1, 2.5, bodyColor)  // waving hand
        } else {
            px(14 + dx, rightArm + dy, 2, 2, bodyColor)
        }
        for col in [3.0, 5, 10, 12] {
            px(col + dx, 11 + dy, 1, shortLegs.contains(col) ? 1 : 2, bodyColor)
        }

        // ----- Eyes -----
        if yawning { eyes = .closed }
        let eyeTop = 5.0 + dy + (squash ? 1 : 0) + eyeLift
        for base in [4.0, 11.0] {
            let x = base + eyeShift + dx
            switch eyes {
            case .open:
                px(x, eyeTop, 1, 2, ink)
            case .down:
                px(x, eyeTop + 1, 1, 2, ink)
            case .wide:
                px(x, eyeTop - 1, 1, 3, ink)
            case .blink:
                px(x, eyeTop + 1, 1, 1, ink)
            case .half:
                px(x, eyeTop + 1, 1, 1, ink)
            case .closed:
                // wide dash, mirrored around the body centre
                px(base == 4 ? x : x - 1, eyeTop + 1, 2, 1, ink)
            case .cross:
                // dizzy  x
                for (cx, cy) in [(-1.0, 0.0), (1, 0), (0, 1), (-1, 2), (1, 2)] {
                    px(x + cx, eyeTop + cy, 1, 1, ink)
                }
            case .happy:
                // little caret  ^
                px(x - 1, eyeTop + 1, 1, 1, ink)
                px(x, eyeTop, 1, 1, ink)
                px(x + 1, eyeTop + 1, 1, 1, ink)
            }
        }

        if blush {
            let pink = Color(red: 1.0, green: 0.55, blue: 0.6)
            px(2.5 + dx, eyeTop + 2, 1.5, 1, pink, 0.9)
            px(12 + dx, eyeTop + 2, 1.5, 1, pink, 0.9)
        }

        if yawning {
            // wide-open mouth
            px(7 + dx, 7.5 + dy + (squash ? 1 : 0), 2, 2, ink)
        }
        if mug {
            // morning coffee held in front, steam curling up
            let white = Color(white: 0.95)
            px(9.5 + dx, 8 + dy + (squash ? 0.5 : 0), 3, 3, white)
            px(12.5 + dx, 8.8 + dy + (squash ? 0.5 : 0), 0.7, 1.4, white)
            px(10 + dx, 8.4 + dy + (squash ? 0.5 : 0), 2, 0.8, Color(red: 0.45, green: 0.28, blue: 0.18))
            let s = t.truncatingRemainder(dividingBy: 1.6) / 1.6
            px(10.5 + dx + (s > 0.5 ? 0.5 : 0), 7 - s * 2.5 + dy, 0.6, 0.9, .white, 0.7 * (1 - s))
        }

        // ----- Accessories unlocked by level -----
        if level >= 3 {
            // bow tie
            let red = Color(red: 0.88, green: 0.18, blue: 0.2)
            let y = 9.2 + dy + (squash ? 0.5 : 0)
            px(6 + dx, y, 1.6, 1.4, red)
            px(8.4 + dx, y, 1.6, 1.4, red)
            px(7.5 + dx, y + 0.3, 1, 0.8, Color(red: 0.6, green: 0.1, blue: 0.12))
        }
        if level >= 5, [.idle, .running, .celebrating, .levelUp].contains(mood), !yawning {
            // shades
            let glass = Color(white: 0.06)
            px(2.8 + eyeShift + dx, eyeTop - 0.2, 3.4, 2.2, glass)
            px(9.8 + eyeShift + dx, eyeTop - 0.2, 3.4, 2.2, glass)
            px(6.2 + eyeShift + dx, eyeTop + 0.2, 3.6, 0.6, glass)
            px(3.2 + eyeShift + dx, eyeTop, 0.8, 0.5, .white, 0.6)  // glint
        }
        if level >= 10, hat == nil, !headphones, !raining {
            // crown
            let gold = Self.gold
            let y = bodyTop - 3 + 0.5
            px(5 + dx, y + 1, 6, 1.5, gold)
            for c in [5.0, 7.5, 10.0] { px(c + dx, y, 1, 1, gold) }
            px(7.75 + dx, y + 1.3, 0.5, 0.5, Color(red: 0.9, green: 0.2, blue: 0.3))
        }

        if let hat, !headphones {
            drawHat(hat, &ctx, originX + dx * u, originY + (bodyTop - 3) * u, u)
        }

        if headphones {
            let band = Color(white: 0.85)
            let cup = Color(red: 0.36, green: 0.55, blue: 0.95)
            px(3 + dx, 1 + dy, 10, 1, band)
            px(2 + dx, 2 + dy, 1, 2, band)
            px(13 + dx, 2 + dy, 1, 2, band)
            px(1 + dx, 4 + dy, 2, 3, cup)
            px(13 + dx, 4 + dy, 2, 3, cup)
        }

        // ----- Effects -----
        switch mood {
        case .sleeping:
            let cycle = t.truncatingRemainder(dividingBy: 2.4)
            if cycle < 1.6 { zed(&ctx, originX + 9.5 * u, originY - 0.2 * u, u) }
            if cycle > 0.8 { zed(&ctx, originX + 12.5 * u, originY - 0.2 * u, u) }
        case .working:
            let dots = Int(t * 3) % 4
            for i in 0..<dots { px(11 + Double(i) * 2, 1, 1, 1, .white) }
        case .celebrating:
            let spots: [(Double, Double, Color)] = [(0, 0, gold), (13, 0, .white), (6, 0, gold)]
            for (i, spot) in spots.enumerated() where Int(t * 5) % 2 == (i % 2) {
                px(spot.0 + 1, spot.1, 1, 3, spot.2)
                px(spot.0, spot.1 + 1, 3, 1, spot.2)
            }
        case .focusing:
            // open book held in front of the body
            let paper = Color(red: 0.96, green: 0.93, blue: 0.85)
            let cover = Color(red: 0.36, green: 0.55, blue: 0.95)
            px(4, 9, 8, 2.5, cover)
            px(4.5, 9.4, 3.25, 1.7, paper)
            px(8.25, 9.4, 3.25, 1.7, paper)
            if t.truncatingRemainder(dividingBy: 6) > 5.6 { px(7.5, 8.6, 1, 2.5, paper) }  // page turning
        case .charged:
            // two hearts taking turns floating up
            let phase = t.truncatingRemainder(dividingBy: 1.2) / 1.2
            let left = Int(t / 1.2) % 2 == 0
            heart(&ctx, originX + (left ? 1.5 : 11.5) * u, originY + (0.8 - phase * 0.8) * u, u, 1 - phase * 0.7)
        case .loud:
            // sound waves bursting out on both sides
            let on = Int(t * 6) % 2 == 0
            for (col, dir) in [(0.0, -1.0), (15.0, 1.0)] {
                px(col + dir * (on ? 0 : 0.5), 1, 0.6, on ? 2 : 1.4, .white, 0.85)
            }
            let red = Color(red: 1.0, green: 0.42, blue: 0.38)
            px(7.5, 0, 1, 1.5, red)    // "!"
            px(7.5, 2, 1, 0.7, red)
        case .levelUp:
            // golden "▲" and sparkles
            let phase = t.truncatingRemainder(dividingBy: 0.6) / 0.6
            let up = Text("▲").font(.system(size: 3.6 * u, weight: .heavy)).foregroundColor(gold)
            ctx.draw(up, at: CGPoint(x: originX + 8 * u, y: originY + (1.2 - phase * 0.8) * u))
            if Int(t * 6) % 2 == 0 { px(2, 0, 1, 1, .white); px(13, 1, 1, 1, gold) } else { px(3, 1, 1, 1, gold); px(12, 0, 1, 1, .white) }
        case .meetingSoon:
            // ringing bell above the head
            let bell = Color(red: 1.0, green: 0.84, blue: 0.35)
            let swing = Int(t * 8) % 2 == 0 ? -0.4 : 0.4
            px(6.5 + swing, 0, 3, 0.8, bell)
            px(6 + swing, 0.8, 4, 1.2, bell)
            px(7.5 + swing, 2.1, 1, 0.6, bell)
            if Int(t * 4) % 2 == 0 {
                px(4.5, 0.6, 0.6, 1, .white, 0.8)
                px(11, 0.6, 0.6, 1, .white, 0.8)
            }
        case .needsYou:
            // pulsing orange "?" bubble next to the raised hand
            let orange = Color(red: 1.0, green: 0.62, blue: 0.2)
            let a = 0.55 + 0.45 * abs(sin(t * 4))
            px(9, 0, 3, 0.8, orange, a)          // top of the ?
            px(11.2, 0.6, 0.8, 1, orange, a)
            px(10, 1.4, 1.2, 0.8, orange, a)
            px(10, 2.6, 1, 0.7, orange, a)       // dot
        case .stuffed:
            // a full-to-the-brim gauge above the head, blinking red
            let red = Color(red: 1.0, green: 0.42, blue: 0.38)
            px(4, 0, 8, 2.2, .white)
            px(4.4, 0.4, 7.2, 1.4, Int(t * 2) % 2 == 0 ? red : red.opacity(0.5))
            px(12, 0.6, 0.6, 1, .white)
            // sweat drop
            let p = t.truncatingRemainder(dividingBy: 1.4) / 1.4
            px(1, 3 + p * 3, 1, 1.4, drop, 1 - p * 0.7)
        case .shush:
            // muted speaker: box + cone + red slash
            px(5, 1, 1.2, 1.2, .white)
            px(6.2, 0.4, 0.8, 2.4, .white)
            let red = Color(red: 1.0, green: 0.42, blue: 0.38)
            for i in 0..<3 { px(8 + Double(i) * 0.8, 0.2 + Double(i) * 0.8, 0.9, 0.9, red) }
            for i in 0..<3 { px(9.6 - Double(i) * 0.8, 0.2 + Double(i) * 0.8, 0.9, 0.9, red) }
        case .tickled:
            let phase = t.truncatingRemainder(dividingBy: 0.9) / 0.9
            heart(&ctx, originX + 13 * u, originY + (1.2 - phase * 1.2) * u, u, 1 - phase * 0.7)
        case .grooving:
            // music notes drifting up
            let phase = t.truncatingRemainder(dividingBy: 1.0)
            note(&ctx, originX + (Int(t) % 2 == 0 ? 0.0 : 14.5) * u, originY + (2.5 - phase * 2.5) * u, u, 1 - phase * 0.6)
        case .waving:
            let phase = t.truncatingRemainder(dividingBy: 0.5) / 0.5
            px(12.5, 0.5 - phase * 0.5, 1, 1, .white, 1 - phase)
        case .proud:
            // battery icon filled green above the head
            let green = Color(red: 0.42, green: 0.85, blue: 0.45)
            px(5, 0, 6, 3, .white)
            px(11, 0.75, 0.75, 1.5, .white)
            px(5.5, 0.5, 5, 2, green)
            if Int(t * 4) % 2 == 0 { px(1, 1, 1, 1, gold); px(14, 0, 1, 1, gold) }
        case .sweating:
            let p = t * 1.3
            let phase = p - p.rounded(.down)
            let row = 3 + (phase * 4).rounded(.down)
            px(14, row, 1, 2, drop, 1 - phase * 0.7)
        default:
            break
        }

        // Rainy day: holds an umbrella while it's quiet, with drops falling around it
        if raining, mood == .idle || mood == .sleeping {
            let canopy = Color(red: 0.45, green: 0.65, blue: 1.0)
            px(13.5, 2, 1, 6, Color(white: 0.8))              // handle
            px(10.5, 1, 7, 1, canopy)                         // canopy
            px(11.5, 0, 5, 1, canopy)
            for (i, col) in [1.0, 6.0, 9.0].enumerated() {
                let phase = (t * 1.6 + Double(i) * 0.37).truncatingRemainder(dividingBy: 1)
                px(col, phase * 12, 0.5, 1.2, drop, 0.8 * (1 - phase * 0.5))
            }
        }

        // Late at night: a little crescent moon keeps it company
        if daypart == .lateNight, mood == .idle, hat == nil {
            px(13, 0, 1.4, 0.6, gold)
            px(12.6, 0.5, 0.8, 1.4, gold)
            px(13, 1.8, 1.4, 0.6, gold)
        }

        // December: a few snowflakes drift past while it's quiet
        if hat == .santa, mood == .idle || mood == .sleeping {
            for (i, col) in [1.0, 14.5, 8.0].enumerated() {
                let period = 3.2 + Double(i) * 0.7
                let phase = (t + Double(i) * 1.3).truncatingRemainder(dividingBy: period) / period
                let drift = sin((t + Double(i)) * 2) * 0.5
                px(col + drift, phase * 13 - 1, 1, 1, .white, 0.95 - 0.6 * phase)
            }
        }
    }

    private static func drawHat(_ hat: MascotHat, _ ctx: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ u: CGFloat) {
        func p(_ c: CGFloat, _ r: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
            ctx.fill(Path(CGRect(x: x + c * u, y: y + r * u, width: w * u, height: h * u)), with: .color(color))
        }
        switch hat {
        case .santa:
            let red = Color(red: 0.88, green: 0.18, blue: 0.2)
            p(7, 0, 4, 1, red)       // tip, leaning right
            p(5, 1, 6, 1, red)
            p(4, 2, 8, 1, .white)    // fluffy brim
            p(11, 0, 1, 1, .white)   // pompom
        case .party:
            let a = Color(red: 0.36, green: 0.55, blue: 0.95)
            let b = Color(red: 1.0, green: 0.84, blue: 0.35)
            p(7.5, 0, 1, 1, b)       // tip
            p(7, 1, 2, 1, a)
            p(6, 2, 4, 1, b)
        }
    }

    /// 5 x 4 pixel heart drawn with smaller pixels (0.6u) so it fits the effect rows above the body.
    private static func heart(_ ctx: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ a: Double) {
        let pink = Color(red: 1.0, green: 0.42, blue: 0.55).opacity(a)
        let p = u * 0.6
        let rows: [[Int]] = [[0, 1, 3, 4], [0, 1, 2, 3, 4], [1, 2, 3], [2]]
        for (r, cols) in rows.enumerated() {
            for c in cols {
                ctx.fill(Path(CGRect(x: x + CGFloat(c) * p, y: y + CGFloat(r) * p, width: p, height: p)),
                         with: .color(pink))
            }
        }
    }

    private static func note(_ ctx: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ a: Double) {
        let glyph = Text("♪")
            .font(.system(size: 4.2 * u, weight: .heavy))
            .foregroundColor(.white.opacity(a))
        ctx.draw(glyph, at: CGPoint(x: x + 1 * u, y: y + 1 * u))
    }

    /// A small bold "z" (a 3x3 pixel z reads as an "I" at this size, so use a glyph).
    private static func zed(_ ctx: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ u: CGFloat) {
        let glyph = Text("z")
            .font(.system(size: 3.6 * u, weight: .heavy, design: .monospaced))
            .foregroundColor(.white.opacity(0.9))
        ctx.draw(glyph, at: CGPoint(x: x + 1.5 * u, y: y + 1.5 * u))
    }
}

// MARK: - Seasonal hats

enum MascotHat: Equatable {
    case santa   // December 1-26
    case party   // December 31 and January 1

    static func current(for date: Date) -> MascotHat? {
        let c = Calendar.current.dateComponents([.month, .day], from: date)
        switch (c.month ?? 0, c.day ?? 0) {
        case (12, 1...26): return .santa
        case (12, 31), (1, 1): return .party
        default: return nil
        }
    }
}

// MARK: - Time of day

enum MascotDaypart: Equatable {
    case morning    // 06:00-09:59: coffee
    case lateNight  // 23:00-03:59: yawning, moon

    static func current(for date: Date) -> MascotDaypart? {
        switch Calendar.current.component(.hour, from: date) {
        case 6...9: return .morning
        case 23, 0...3: return .lateNight
        default: return nil
        }
    }
}

// MARK: - Cursor

/// Where the mascot sits on screen: the right ear of the notch on the built-in display.
enum MascotGeometry {
    @MainActor static var anchor: CGPoint {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
        guard let frame = screen?.frame else { return .zero }
        return CGPoint(x: frame.midX + 115, y: frame.maxY - 16)
    }

    @MainActor static func cursorDistance() -> CGFloat {
        let p = NSEvent.mouseLocation, a = anchor
        return hypot(p.x - a.x, p.y - a.y)
    }
}

/// Reads the cursor position on each animation frame (no event monitor, no permission needed).
/// The eyes only follow it while it moves; after a few still seconds they wander again.
@MainActor
final class CursorWatcher {
    static let shared = CursorWatcher()
    private var last: CGPoint = .zero
    private var lastMove: Double = -.infinity
    private let followFor: Double = 6

    // Tickling: the cursor wiggling left-right quickly, close to the mascot.
    private var lastDirection: CGFloat = 0
    private var reversals: [Double] = []
    private var tickledUntil: Double = -.infinity

    func isTickled(at t: Double) -> Bool { t < tickledUntil }

    private func trackWiggle(from old: CGPoint, to new: CGPoint, at t: Double) {
        let dx = new.x - old.x
        guard abs(dx) > 4 else { return }
        let direction: CGFloat = dx > 0 ? 1 : -1
        defer { lastDirection = direction }
        guard lastDirection != 0, direction != lastDirection,
            MascotGeometry.cursorDistance() < 160
        else { return }
        reversals.append(t)
        reversals.removeAll { t - $0 > 1.2 }
        if reversals.count >= 4 {
            tickledUntil = t + 2.5
            reversals.removeAll()
        }
    }

    func look(at t: Double) -> CGPoint? {
        let p = NSEvent.mouseLocation
        if hypot(p.x - last.x, p.y - last.y) > 2 {
            trackWiggle(from: last, to: p, at: t)
            last = p
            lastMove = t
        }
        guard t - lastMove < followFor else { return nil }
        let a = MascotGeometry.anchor
        let dx = p.x - a.x, dy = a.y - p.y  // dy > 0: cursor below the mascot
        let x = max(-1, min(1, dx / 120))
        let y = max(0, min(1, (dy - 40) / 200))
        return CGPoint(x: x, y: y)
    }
}

#Preview {
    HStack(spacing: 16) {
        ForEach(MascotMood.allCases, id: \.self) { mood in
            VStack {
                MascotCanvas(mood: mood, size: 64)
                Text(mood.rawValue).font(.caption).foregroundStyle(.gray)
            }
        }
    }
    .padding(20)
    .background(.black)
}

// MARK: - Animated logo (notchmac)

/// The notchmac logo tile: the mascot under a notch on a dark squircle. Used for the Dock icon.
struct MascotLogoTile: View {
    let mood: MascotMood
    let time: Double

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 0.16, green: 0.12, blue: 0.11), Color(red: 0.05, green: 0.045, blue: 0.045)],
                    startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .fill(RadialGradient(
                            colors: [Color(red: 0.85, green: 0.47, blue: 0.34).opacity(0.38), .clear],
                            center: .center, startRadius: 10, endRadius: 380)))
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 4))
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
            UnevenRoundedRectangle(bottomLeadingRadius: 46, bottomTrailingRadius: 46)
                .fill(Color.black)
                .frame(width: 380, height: 92)
                .offset(y: -412 + 46)
            MascotCanvas(mood: mood, size: 420, fixedTime: time)
                .offset(y: 40)
        }
        .frame(width: 1024, height: 1024)
    }
}

/// Drives the animated notchmac logo: the menu bar icon always, the Dock icon while it is visible.
/// Frames follow the mascot's live mood, so the logo works, sleeps and celebrates with Claude.
@MainActor
final class MascotLogoAnimator: ObservableObject {
    static let shared = MascotLogoAnimator()
    @Published private(set) var menuBarImage = NSImage(size: NSSize(width: 22, height: 18))
    private var timer: Timer?
    private var dockWasAnimated = false

    private init() {
        // Created while the App struct initialises, before NSApp exists: draw the first frame on the next run loop turn.
        DispatchQueue.main.async { [weak self] in self?.render() }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.render() }
        }
    }

    private func render() {
        let mood = NotchMascotModel.shared.mood
        let t = Date().timeIntervalSinceReferenceDate
        let scale = NSScreen.main?.backingScaleFactor ?? 2

        if Defaults[.menubarIcon] {
            let size = NSSize(width: 22, height: 18)
            let r = ImageRenderer(content: MascotCanvas(mood: mood, size: 16, fixedTime: t)
                .frame(width: size.width, height: size.height))
            r.scale = scale
            r.isOpaque = false
            if let cg = r.cgImage {
                menuBarImage = NSImage(cgImage: cg, size: size)
            }
        }

        // The Dock icon only shows while Settings (or another window) makes the app a regular app.
        guard let app = NSApp else { return }
        if app.activationPolicy() == .regular {
            let r = ImageRenderer(content: MascotLogoTile(mood: mood, time: t))
            r.scale = 256.0 / 1024.0
            r.isOpaque = false
            if let cg = r.cgImage {
                app.applicationIconImage = NSImage(cgImage: cg, size: NSSize(width: 256, height: 256))
                dockWasAnimated = true
            }
        } else if dockWasAnimated {
            app.applicationIconImage = nil
            dockWasAnimated = false
        }
    }
}
