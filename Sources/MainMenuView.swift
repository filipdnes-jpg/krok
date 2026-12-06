import SwiftUI
import UIKit

/// Hlavné menu „Krok“: tri kruhy spojené hladkými krčkami (metaball) a gulička s logom,
/// ktorú používateľ potiahne na cieľ. Ciele sa dajú aj ťuknúť.
/// Prepis webového náhľadu (index.html → setupHub, meta()).
struct MainMenuView: View {
    @Binding var useCustomTime: Bool
    @Binding var leaveAt: Date
    var onOpen: (TripDirection) -> Void
    var onSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Horná lišta
            HStack {
                HStack(spacing: 10) {
                    Image("Feet")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 34)
                        .foregroundStyle(.black)
                    Text("Krok").font(.system(size: 22, weight: .bold))
                }
                Spacer()
                Button(action: onSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 22, weight: .regular))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Nastavenia")
            }
            .foregroundStyle(.black)
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .frame(height: 52)

            HubView(onOpen: onOpen)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 400)

            TimePill(useCustomTime: $useCustomTime, leaveAt: $leaveAt)
                .padding(.horizontal, 20)

            HStack(alignment: .top, spacing: 28) {
                Text("KROK \(Bundle.main.shortVersion)")
                Text("ŽILINA ⇄ ČADCA")
                Spacer()
            }
            .font(.system(size: 10.5, design: .monospaced))
            .tracking(0.6)
            .foregroundStyle(Color(red: 0.42, green: 0.42, blue: 0.44))
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 8)
        }
        .background(DotGridBackground().ignoresSafeArea())
    }
}

// MARK: - Pozadie s bodkami

struct DotGridBackground: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0xD9 / 255, green: 0xD9 / 255, blue: 0xDB / 255)))
            let step: CGFloat = 14
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(.black.opacity(0.13)))
                    x += step
                }
                y += step
            }
        }
    }
}

// MARK: - Kruhy + gulička

private struct HubTarget: Identifiable {
    let direction: TripDirection
    let number: String
    let icon: String
    let center: CGPoint
    let radius: CGFloat
    /// Poloha petrolejového odlesku (ako v CSS: „circle at x% y%“)
    let glint: UnitPoint
    var id: String { direction.rawValue }
}

struct HubView: View {
    var onOpen: (TripDirection) -> Void

    @State private var ballPos: CGPoint?
    @State private var dragStart: CGPoint?
    @State private var hot: TripDirection?
    @State private var dragging = false
    @State private var sinking = false

    var body: some View {
        GeometryReader { geo in
            let L = layout(geo.size)
            let home = L.home
            let pos = ballPos ?? home
            let rb = L.ballRadius

            ZStack(alignment: .topLeading) {
                // Čierny tvar: kruhy + krčky + gulička + krčok guličky
                Canvas { ctx, _ in
                    for t in L.targets {
                        ctx.fill(Path(ellipseIn: CGRect(x: t.center.x - t.radius, y: t.center.y - t.radius,
                                                        width: t.radius * 2, height: t.radius * 2)), with: .color(.black))
                    }
                    for (i, j) in [(0, 1), (1, 2)] {
                        let a = L.targets[i], b = L.targets[j]
                        if let p = Metaball.neck(a.center, a.radius, b.center, b.radius, v: 0.56, maxDistance: 9999) {
                            ctx.fill(p, with: .color(.black))
                        }
                    }
                    if let n = L.targets.min(by: { dist($0.center, pos) - $0.radius < dist($1.center, pos) - $1.radius }),
                       let p = Metaball.neck(n.center, n.radius, pos, rb, v: 0.5, maxDistance: n.radius + rb + 30 * L.unit) {
                        ctx.fill(p, with: .color(.black))
                    }
                    ctx.fill(Path(ellipseIn: CGRect(x: pos.x - rb, y: pos.y - rb, width: rb * 2, height: rb * 2)), with: .color(.black))
                }

                // Kruhy (tlačidlá)
                ForEach(L.targets) { t in
                    TargetDisc(target: t, unit: L.unit, isHot: hot == t.direction)
                        .position(t.center)
                        .onTapGesture { open(t.direction) }
                }

                // Gulička
                Circle()
                    .fill(.black)
                    .overlay(
                        Image("Feet")
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .foregroundStyle(.white)
                            .frame(width: rb * 2 * 0.56)
                    )
                    .frame(width: rb * 2, height: rb * 2)
                    .scaleEffect(sinking ? 0.4 : (hot != nil ? 0.82 : (dragging ? 1.06 : 1)))
                    .animation(.easeOut(duration: 0.25), value: hot)
                    .animation(.easeOut(duration: 0.25), value: dragging)
                    .position(pos)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("hub"))
                            .onChanged { v in
                                if dragStart == nil {
                                    dragStart = CGPoint(x: pos.x - v.startLocation.x, y: pos.y - v.startLocation.y)
                                    dragging = true
                                }
                                guard let s = dragStart else { return }
                                let x = min(max(rb, v.location.x + s.x), geo.size.width - rb)
                                let y = min(max(rb, v.location.y + s.y), geo.size.height - rb)
                                let p = CGPoint(x: x, y: y)
                                ballPos = p
                                let best = L.targets.min { dist($0.center, p) / $0.radius < dist($1.center, p) / $1.radius }
                                let newHot = (best.map { dist($0.center, p) / $0.radius < 0.8 } ?? false) ? best?.direction : nil
                                if newHot != hot {
                                    hot = newHot
                                    if newHot != nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                                }
                            }
                            .onEnded { _ in
                                dragStart = nil
                                dragging = false
                                if let h = hot, let t = L.targets.first(where: { $0.direction == h }) {
                                    withAnimation(.easeOut(duration: 0.2)) { ballPos = t.center }
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                        withAnimation(.easeOut(duration: 0.25)) { sinking = true }
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { open(h) }
                                    }
                                } else {
                                    hot = nil
                                    withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { ballPos = nil }
                                }
                            }
                    )
                    .accessibilityLabel("Gulička – potiahni ju na cieľ")

                // Popis pod tvarom
                Text(hintText)
                    .font(.system(size: 15))
                    .foregroundStyle(Color(red: 0.23, green: 0.23, blue: 0.24))
                    .multilineTextAlignment(.center)
                    .frame(width: geo.size.width - 40)
                    .position(x: geo.size.width / 2, y: geo.size.height - 14)
            }
            .coordinateSpace(name: "hub")
        }
        .onAppear { reset() }
    }

    private var hintText: AttributedString {
        guard let h = hot else { return AttributedString("Potiahni guličku tam, kam ideš") }
        var title = AttributedString(h.title)
        title.font = .system(size: 15, weight: .bold)
        return title + AttributedString(" · " + h.subtitle)
    }

    private func open(_ d: TripDirection) {
        onOpen(d)
        // po návrate späť nech je gulička doma
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { reset() }
    }

    private func reset() {
        ballPos = nil; hot = nil; dragging = false; sinking = false; dragStart = nil
    }

    // Rozloženie podľa webového náhľadu (jednotka u = min(W/380, H/450))
    private func layout(_ size: CGSize) -> (targets: [HubTarget], home: CGPoint, ballRadius: CGFloat, unit: CGFloat) {
        let hubH = size.height - 34   // miesto pre popis dole
        let u = min(size.width / 380, hubH / 450)
        let cx = size.width / 2 + 14 * u, cy = hubH / 2
        func P(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: cx + dx * u, y: cy + dy * u) }
        let targets = [
            HubTarget(direction: .home, number: "01", icon: "house.fill", center: P(-5, -135), radius: 80 * u, glint: UnitPoint(x: 0.72, y: 0.78)),
            HubTarget(direction: .uniza, number: "02", icon: "graduationcap.fill", center: P(75, 20), radius: 64 * u, glint: UnitPoint(x: 0.28, y: 0.80)),
            HubTarget(direction: .predmestska, number: "03", icon: "mappin.and.ellipse", center: P(-15, 150), radius: 60 * u, glint: UnitPoint(x: 0.75, y: 0.70)),
        ]
        return (targets, P(-115, 15), 52 * u, u)
    }
}

private func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

// MARK: - Kruh cieľa („štúdiová fotka“)

private struct TargetDisc: View {
    let target: HubTarget
    let unit: CGFloat
    let isHot: Bool

    var body: some View {
        let d = (target.radius - 6 * unit) * 2
        let far = farthestCorner(UnitPoint(x: 0.3, y: 0.26)) * d
        let glintFar = farthestCorner(target.glint) * d
        ZStack {
            Circle().fill(RadialGradient(stops: [
                .init(color: Color(white: 0xA6 / 255.0), location: 0),
                .init(color: Color(white: 0x8A / 255.0), location: 0.34),
                .init(color: Color(white: 0x5A / 255.0), location: 0.58),
                .init(color: Color(white: 0x1C / 255.0), location: 0.80),
                .init(color: .black, location: 0.94),
            ], center: UnitPoint(x: 0.3, y: 0.26), startRadius: 0, endRadius: far))
            Circle().fill(RadialGradient(colors: [Color(red: 38 / 255, green: 118 / 255, blue: 160 / 255).opacity(0.62), .clear],
                                         center: target.glint, startRadius: 0, endRadius: glintFar * 0.48))
            // vnútorné tiene: inset 0 0 10px 3px #000 a inset -14px -10px 26px rgba(0,0,0,.55)
            Circle().stroke(Color.black, lineWidth: 8).blur(radius: 5)
            Circle().stroke(Color.black.opacity(0.55), lineWidth: 60).blur(radius: 13)
                .offset(x: -14, y: -10)

            VStack(spacing: 5) {
                Image(systemName: target.icon).font(.system(size: 22))
                HStack(alignment: .top, spacing: 2) {
                    Text(target.direction.title).font(.system(size: max(12, target.radius * 0.19), weight: .semibold))
                    Text(target.number).font(.system(size: 9, weight: .medium)).opacity(0.75)
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
        }
        .frame(width: d, height: d)
        .clipShape(Circle())
        .contentShape(Circle())
        .scaleEffect(isHot ? 1.06 : 1)
        .brightness(isHot ? 0.12 : 0)
        .saturation(isHot ? 1.3 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: isHot)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Vzdialenosť stredu prechodu od najvzdialenejšieho rohu (v násobkoch strany) – ako v CSS.
    private func farthestCorner(_ c: UnitPoint) -> CGFloat {
        let dx = max(c.x, 1 - c.x), dy = max(c.y, 1 - c.y)
        return sqrt(dx * dx + dy * dy)
    }
}

// MARK: - Prepínač Hneď / Neskôr

private struct TimePill: View {
    @Binding var useCustomTime: Bool
    @Binding var leaveAt: Date

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                segment(title: "Hneď", sup: Fmt.time(Date()), selected: !useCustomTime) { useCustomTime = false }
                segment(title: "Neskôr", sup: useCustomTime ? Fmt.time(leaveAt) : "+", selected: useCustomTime) {
                    if leaveAt < Date() { leaveAt = Date().addingTimeInterval(15 * 60) }
                    useCustomTime = true
                }
            }
            .padding(6)
            .background(Capsule().fill(.black))
            .frame(maxWidth: 300)
            .animation(.easeInOut(duration: 0.3), value: useCustomTime)

            if useCustomTime {
                HStack(spacing: 8) {
                    DatePicker("Odchod o", selection: $leaveAt, in: Date()..., displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .colorScheme(.dark)
                        .padding(.horizontal, 6)
                        .background(Capsule().fill(.black))
                    ForEach([15, 30, 60], id: \.self) { m in
                        Button("+\(m)") { leaveAt = Date().addingTimeInterval(Double(m) * 60) }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(minWidth: 48, minHeight: 40)
                            .overlay(Capsule().stroke(.black, lineWidth: 1.5))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    private func segment(title: String, sup: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .medium))
                Text(sup).font(.system(size: 9, weight: .medium)).opacity(0.75)
            }
            .foregroundStyle(selected ? Color.black : Color.white)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Capsule().fill(selected ? Color.white : Color.clear))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Metaball krčok medzi dvoma kruhmi

enum Metaball {
    static func neck(_ c1: CGPoint, _ r1: CGFloat, _ c2: CGPoint, _ r2: CGFloat, v: CGFloat, maxDistance: CGFloat) -> Path? {
        let d = dist(c1, c2)
        if d > maxDistance || d <= abs(r1 - r2) { return nil }
        func acosC(_ x: CGFloat) -> CGFloat { acos(min(1, max(-1, x))) }
        var u1: CGFloat = 0, u2: CGFloat = 0
        if d < r1 + r2 {
            u1 = acosC((r1 * r1 + d * d - r2 * r2) / (2 * r1 * d))
            u2 = acosC((r2 * r2 + d * d - r1 * r1) / (2 * r2 * d))
        }
        let ab = atan2(c2.y - c1.y, c2.x - c1.x)
        let ms = acosC((r1 - r2) / d)
        let pi = CGFloat.pi
        let a1 = ab + u1 + (ms - u1) * v
        let a2 = ab - u1 - (ms - u1) * v
        let a3 = ab + pi - u2 - (pi - u2 - ms) * v
        let a4 = ab - pi + u2 + (pi - u2 - ms) * v
        func V(_ c: CGPoint, _ a: CGFloat, _ r: CGFloat) -> CGPoint { CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
        let p1 = V(c1, a1, r1), p2 = V(c1, a2, r1), p3 = V(c2, a3, r2), p4 = V(c2, a4, r2)
        let tr = r1 + r2
        let k = min(v * 2.4, dist(p1, p3) / tr) * min(1, d * 2 / tr)
        let h1 = r1 * k, h2 = r2 * k
        let q1 = V(p1, a1 - pi / 2, h1), q2 = V(p2, a2 + pi / 2, h1)
        let q3 = V(p3, a3 + pi / 2, h2), q4 = V(p4, a4 - pi / 2, h2)
        var path = Path()
        path.move(to: p1)
        path.addCurve(to: p3, control1: q1, control2: q3)
        path.addLine(to: p4)
        path.addCurve(to: p2, control1: q4, control2: q2)
        path.closeSubpath()
        return path
    }
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
}
