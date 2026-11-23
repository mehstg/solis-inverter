//
//  PowerFlowView.swift
//  SolisMonitor
//
//  The main screen: solar panel at the top, battery left, grid pylon right, house at the
//  bottom, joined by dashed lines through a central hub. Dashes move in the direction power
//  is flowing; each line keeps its colour.
//

import SwiftUI

struct PowerFlowView: View {
    let snapshot: InverterSnapshot?
    /// Points per reference-screen unit (see `ReferenceScreen`).
    let scale: CGFloat

    var body: some View {
        let layout = FlowLayout(scale: scale)
        ZStack(alignment: .topLeading) {
            FlowLinesView(layout: layout, lines: flowLines(layout))
            Canvas { context, _ in
                layout.drawIcons(in: context, soc: snapshot?[.batterySOC])
            }
            labels(layout)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .font(.system(size: layout.fontSize))
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    // MARK: Lines

    /// Below this many watts a line is drawn dim and still.
    static let idleThreshold = 10.0

    private func flowLines(_ layout: FlowLayout) -> [FlowLine] {
        func direction(_ watts: Double?, positiveIsTowardHub: Bool) -> FlowLine.Direction {
            guard let watts, abs(watts) >= Self.idleThreshold else { return .idle }
            return (watts > 0) == positiveIsTowardHub ? .towardHub : .awayFromHub
        }
        return [
            FlowLine(segment: layout.solarLine, color: Palette.solar,
                     direction: direction(snapshot?.solarFlow, positiveIsTowardHub: true)),
            // batteryFlow: + discharging, i.e. battery → hub
            FlowLine(segment: layout.batteryLine, color: Palette.battery,
                     direction: direction(snapshot?.batteryFlow, positiveIsTowardHub: true)),
            // gridFlow: + exporting, i.e. hub → grid
            FlowLine(segment: layout.gridLine, color: Palette.grid,
                     direction: direction(snapshot?.gridFlow, positiveIsTowardHub: false)),
            FlowLine(segment: layout.houseLine, color: Palette.house,
                     direction: direction(snapshot?.houseFlow, positiveIsTowardHub: false)),
        ]
    }

    // MARK: Labels

    @ViewBuilder
    private func labels(_ layout: FlowLayout) -> some View {
        // Beside the vertical lines
        label(Format.watts(snapshot?.solarFlow), leadingAt: layout.besideVertical(layout.solarLine))
        label(Format.watts(snapshot?.houseFlow), leadingAt: layout.besideVertical(layout.houseLine))
        // Above the horizontal lines
        label(Format.watts(snapshot?.batteryFlow), centredAt: layout.aboveHorizontal(layout.batteryLine))
        label(Format.watts(snapshot?.gridFlow), centredAt: layout.aboveHorizontal(layout.gridLine))
        // Battery: voltage above (in place of battery temperature), state of charge below
        label(Format.volts(snapshot?[.batteryVoltage]), centredAt: layout.above(layout.batteryRect))
        label(Format.percent(snapshot?[.batterySOC]), centredAt: layout.below(layout.batteryRect))
        // Pylon: grid frequency above, grid voltage below
        label(Format.hertz(snapshot?[.gridFrequency]), centredAt: layout.above(layout.pylonRect))
        label(Format.volts(snapshot?[.gridVoltage]), centredAt: layout.below(layout.pylonRect))
    }

    private func label(_ text: String, centredAt point: CGPoint) -> some View {
        Text(text)
            .fixedSize()
            .position(point)
    }

    private func label(_ text: String, leadingAt point: CGPoint) -> some View {
        let width = 200 * scale
        return Text(text)
            .fixedSize()
            .frame(width: width, alignment: .leading)
            .position(x: point.x + width / 2, y: point.y)
    }

    // MARK: Accessibility

    private var accessibilitySummary: String {
        guard let s = snapshot else { return "No data" }
        var parts = ["Solar \(Format.watts(s.solarFlow))"]
        if let battery = s.batteryFlow {
            let verb = abs(battery) < Self.idleThreshold ? "idle" : battery > 0 ? "discharging" : "charging"
            parts.append("Battery \(verb) \(Format.watts(battery)), \(Format.percent(s[.batterySOC]))")
        }
        if let grid = s.gridFlow {
            let verb = abs(grid) < Self.idleThreshold ? "idle" : grid > 0 ? "exporting" : "importing"
            parts.append("Grid \(verb) \(Format.watts(grid))")
        }
        parts.append("House \(Format.watts(s.houseFlow))")
        return parts.joined(separator: ". ")
    }
}

// MARK: - Animated lines

struct FlowLine {
    enum Direction { case towardHub, awayFromHub, idle }

    /// Drawn from the outer icon to the hub.
    let segment: (from: CGPoint, to: CGPoint)
    let color: Color
    let direction: Direction
}

private struct FlowLinesView: View {
    let layout: FlowLayout
    let lines: [FlowLine]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animating = lines.contains { $0.direction != .idle }
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animating)) { timeline in
            Canvas { context, _ in
                let speed = layout.dashSpeed * (reduceMotion ? 0.4 : 1)
                let period = layout.dash.reduce(0, +)
                let offset = CGFloat((timeline.date.timeIntervalSinceReferenceDate * speed)
                    .truncatingRemainder(dividingBy: Double(period)))
                for line in lines {
                    var path = Path()
                    path.move(to: line.segment.from)
                    path.addLine(to: line.segment.to)
                    // A decreasing dash phase moves dashes forward along the path (outer → hub).
                    let phase: CGFloat = switch line.direction {
                    case .towardHub: -offset
                    case .awayFromHub: offset
                    case .idle: 0
                    }
                    let style = StrokeStyle(lineWidth: layout.lineWidth, lineCap: .round,
                                            dash: layout.dash, dashPhase: phase)
                    let color = line.direction == .idle ? line.color.opacity(0.3) : line.color
                    context.stroke(path, with: .color(color), style: style)
                }
            }
        }
    }
}

// MARK: - Geometry

/// Positions of everything on the power-flow screen. Coordinates are measured from the
/// 640 × 512 reference screenshot and multiplied by `scale`, so the drawing keeps the
/// reference's proportions at any size.
struct FlowLayout {
    let scale: CGFloat

    init(scale: CGFloat) {
        self.scale = scale
    }

    /// Converts reference units to points.
    private func u(_ value: CGFloat) -> CGFloat { value * scale }
    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: u(x), y: u(y)) }
    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: u(x), y: u(y), width: u(w), height: u(h))
    }

    var size: CGSize { CGSize(width: u(ReferenceScreen.width), height: u(ReferenceScreen.height)) }

    var fontSize: CGFloat { u(ReferenceScreen.fontSize) }
    var lineWidth: CGFloat { u(5) }
    /// Dash and gap. Round caps add `lineWidth` to each dash, so visually ≈ 12 on, 7 off.
    var dash: [CGFloat] { [u(7), u(12)] }
    /// Reference units per second.
    var dashSpeed: Double { Double(u(45)) }
    var iconLineWidth: CGFloat { u(3) }
    private var gap: CGFloat { u(6) }

    var hub: CGPoint { point(320, 256) }
    var hubRadius: CGFloat { u(10) }

    // Solar panel, drawn in its own 121 × 70 unit grid (see `panelPath`); spans x 250–371,
    // y 12–82 on the reference screen.
    private var panelOrigin: CGPoint { point(320 - 70.3, 12) }
    private var panelAttachY: CGFloat { panelOrigin.y + u(67) }

    var batteryRect: CGRect { rect(70, 256 - 53, 30, 106) }
    /// Vertically placed so the middle bracing crosses at the hub's height.
    var pylonRect: CGRect { rect(530, 256 - 57, 40, 114) }
    var houseRect: CGRect { rect(270, 422, 100, 70) }

    // Lines run from the outer icon to the hub.
    var solarLine: (from: CGPoint, to: CGPoint) {
        (CGPoint(x: hub.x, y: panelAttachY + gap + lineWidth / 2),
         CGPoint(x: hub.x, y: hub.y - hubRadius - gap - lineWidth / 2))
    }
    var houseLine: (from: CGPoint, to: CGPoint) {
        (CGPoint(x: hub.x, y: houseRect.minY - gap - lineWidth / 2),
         CGPoint(x: hub.x, y: hub.y + hubRadius + gap + lineWidth / 2))
    }
    var batteryLine: (from: CGPoint, to: CGPoint) {
        (CGPoint(x: batteryRect.maxX + gap + lineWidth / 2, y: hub.y),
         CGPoint(x: hub.x - hubRadius - gap - lineWidth / 2, y: hub.y))
    }
    var gridLine: (from: CGPoint, to: CGPoint) {
        let legX = pylonRect.minX + Self.pylonLegX(at: 0.5, left: true) * pylonRect.width
        return (CGPoint(x: legX - gap - lineWidth / 2, y: hub.y),
                CGPoint(x: hub.x + hubRadius + gap + lineWidth / 2, y: hub.y))
    }

    // Label anchors
    func besideVertical(_ line: (from: CGPoint, to: CGPoint)) -> CGPoint {
        CGPoint(x: line.from.x + lineWidth / 2 + u(8), y: (line.from.y + line.to.y) / 2)
    }
    func aboveHorizontal(_ line: (from: CGPoint, to: CGPoint)) -> CGPoint {
        CGPoint(x: (line.from.x + line.to.x) / 2, y: hub.y - lineWidth / 2 - u(4) - fontSize * 0.65)
    }
    func above(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.minY - gap - fontSize * 0.65)
    }
    func below(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.maxY + gap + fontSize * 0.65)
    }

    // MARK: Drawing

    func drawIcons(in context: GraphicsContext, soc: Double?) {
        let stroke = StrokeStyle(lineWidth: iconLineWidth, lineCap: .round, lineJoin: .round)

        context.stroke(panelPath(), with: .color(.white), style: stroke)
        context.stroke(pylonPath(), with: .color(.white), style: stroke)
        context.stroke(housePath(), with: .color(.white), style: stroke)
        drawBattery(in: context, soc: soc)

        let hubRect = CGRect(x: hub.x - hubRadius, y: hub.y - hubRadius, width: hubRadius * 2, height: hubRadius * 2)
        context.fill(Path(ellipseIn: hubRect), with: .color(.white))
    }

    /// A skewed grid: five cells along the top row and three below, as in the screenshot.
    private func panelPath() -> Path {
        let o = panelOrigin
        // Cell vectors in panel units: along a row, and down a column.
        let along = CGVector(dx: 20.2, dy: -2), down = CGVector(dx: 20, dy: 30)
        func p(_ i: CGFloat, _ j: CGFloat) -> CGPoint {
            CGPoint(x: o.x + u(i * along.dx + j * down.dx),
                    y: o.y + u(10 + i * along.dy + j * down.dy))
        }
        var path = Path()
        path.addLines([p(0, 0), p(5, 0), p(5, 1), p(0, 1)])
        path.closeSubpath()
        path.addLines([p(0, 1), p(3, 1), p(3, 2), p(0, 2)])
        path.closeSubpath()
        for i in 1...4 { path.move(to: p(CGFloat(i), 0)); path.addLine(to: p(CGFloat(i), 1)) }
        for i in 1...2 { path.move(to: p(CGFloat(i), 1)); path.addLine(to: p(CGFloat(i), 2)) }
        return path
    }

    /// x of a pylon leg at height y (both 0…1 within the pylon's rect, 0 = top).
    static func pylonLegX(at y: CGFloat, left: Bool) -> CGFloat {
        left ? 0.35 * (1 - y) : 0.65 + 0.35 * y
    }

    private func pylonPath() -> Path {
        let r = pylonRect
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        func leftLeg(_ y: CGFloat) -> CGPoint { p(Self.pylonLegX(at: y, left: true), y) }
        func rightLeg(_ y: CGFloat) -> CGPoint { p(Self.pylonLegX(at: y, left: false), y) }
        var path = Path()
        path.move(to: p(0.08, 0)); path.addLine(to: p(0.92, 0))              // cross-arm
        path.move(to: leftLeg(0)); path.addLine(to: leftLeg(1))
        path.move(to: rightLeg(0)); path.addLine(to: rightLeg(1))
        path.move(to: leftLeg(0.2)); path.addLine(to: rightLeg(0.5))         // upper X
        path.move(to: rightLeg(0.2)); path.addLine(to: leftLeg(0.5))
        path.move(to: leftLeg(0.5)); path.addLine(to: rightLeg(1))           // lower X
        path.move(to: rightLeg(0.5)); path.addLine(to: leftLeg(1))
        return path
    }

    private func housePath() -> Path {
        let r = houseRect
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.addLines([p(0, 0.3), p(0.5, 0), p(1, 0.3)])                    // roof
        path.closeSubpath()                                                   // eaves line
        path.addLines([p(0.1, 0.3), p(0.1, 1), p(0.9, 1), p(0.9, 0.3)])      // walls
        return path
    }

    private func drawBattery(in context: GraphicsContext, soc: Double?) {
        let r = batteryRect
        let lw = iconLineWidth
        let nubHeight = u(4)
        let body = CGRect(x: r.minX, y: r.minY + nubHeight, width: r.width, height: r.height - nubHeight)
        let nub = CGRect(x: r.midX - r.width * 0.14, y: r.minY, width: r.width * 0.28, height: nubHeight + lw / 2)

        context.fill(Path(roundedRect: nub, cornerSize: CGSize(width: u(2), height: u(2))), with: .color(.white))
        context.stroke(Path(body.insetBy(dx: lw / 2, dy: lw / 2)), with: .color(.white), lineWidth: lw)

        guard let soc else { return }
        let inner = body.insetBy(dx: lw + u(1.5), dy: lw + u(1.5))
        let fraction = (soc / 100).clamped(to: 0...1)
        let fill = CGRect(x: inner.minX, y: inner.maxY - inner.height * fraction,
                          width: inner.width, height: inner.height * fraction)
        context.fill(Path(fill), with: .color(Palette.batteryFill(soc: soc)))
    }
}

#Preview("Power flow (demo)") {
    PowerFlowView(snapshot: DemoDataGenerator.previewSnapshot(), scale: 0.6)
        .foregroundStyle(.white)
        .background(.black)
}

#Preview("No data") {
    PowerFlowView(snapshot: nil, scale: 0.6)
        .foregroundStyle(.white)
        .background(.black)
}
