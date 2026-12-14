//
//  ClockDialPicker.swift
//  AlarmClock
//
//  Clock-dial time picker, like the Material TimePicker on Android.
//  The iOS DatePicker has no dial style, so it is drawn here.
//
//  Layout:
//    - Header: "HH : mm". Tapping switches between editing the hour and the minute.
//    - Dial:
//        * hour: two rings for 24 hours (outer = 12, 1…11 / inner = 00, 13…23)
//        * minute: one ring (labels 00, 05 … 55; dragging moves in 1-minute steps)
//    - Drag or tap to select. After the hour is chosen, the minute is edited next.
//
//  Coordinates:
//    0° points up (12 o'clock), clockwise is positive.
//    Screen y points down, so the angle of (dx, dy) is atan2(dx, -dy).
//
//  Ring hit test (hour only):
//    closer to the center than halfway between the outer and inner radius = inner ring (13…23, 00).
//

import SwiftUI

struct ClockDialPicker: View {
    /// Hour, 0…23.
    @Binding var hour: Int
    /// Minute, 0…59.
    @Binding var minute: Int

    /// Which part is being edited.
    private enum Phase {
        case hour
        case minute
    }
    @State private var phase: Phase = .hour

    /// Side of the dial in points.
    private static let dialSide: CGFloat = 280

    var body: some View {
        VStack(spacing: 8) {
            header
            // A fixed square. GeometryReader is flexible and takes the size it is offered; with
            // only a maximum width the dial grew taller than wide and left a large gap above it
            // (the inferred cause of the gap seen on an iPad in 1.2.0).
            dial
                .frame(width: Self.dialSide, height: Self.dialSide)
            Text(phase == .hour ? "Tap or drag to choose the hour" : "Tap or drag to choose the minute")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 2) {
            Text(String(format: "%02d", hour))
                .font(.system(size: 48, weight: .light, design: .rounded))
                .foregroundStyle(phase == .hour ? Color.accentColor : Color.secondary)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { phase = .hour } }
                .accessibilityLabel("Hour \(hour)")

            Text(":")
                .font(.system(size: 48, weight: .light, design: .rounded))
                .foregroundStyle(.secondary)

            Text(String(format: "%02d", minute))
                .font(.system(size: 48, weight: .light, design: .rounded))
                .foregroundStyle(phase == .minute ? Color.accentColor : Color.secondary)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { phase = .minute } }
                .accessibilityLabel("Minute \(minute)")
        }
    }

    // MARK: - Dial

    private var dial: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let outerR = side / 2 - 22
            let innerR = outerR - 38

            ZStack {
                Circle()
                    .fill(Color(.tertiarySystemFill))

                hand(center: center, outerR: outerR, innerR: innerR)

                if phase == .hour {
                    // Outer ring: 12, 1, 2, …, 11
                    ForEach(0..<12, id: \.self) { i in
                        numberLabel(
                            text: "\(i == 0 ? 12 : i)",
                            index: i,
                            radius: outerR,
                            center: center,
                            isSelected: !hourIsInner && outerIndex == i
                        )
                    }
                    // Inner ring: 00, 13, 14, …, 23
                    ForEach(0..<12, id: \.self) { i in
                        numberLabel(
                            text: String(format: "%02d", i == 0 ? 0 : i + 12),
                            index: i,
                            radius: innerR,
                            center: center,
                            isSelected: hourIsInner && innerIndex == i,
                            isSmall: true
                        )
                    }
                } else {
                    // Minutes: 00, 05, …, 55
                    ForEach(0..<12, id: \.self) { i in
                        numberLabel(
                            text: String(format: "%02d", i * 5),
                            index: i,
                            radius: outerR,
                            center: center,
                            isSelected: minute == i * 5
                        )
                    }
                }
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        update(at: value.location, center: center, outerR: outerR, innerR: innerR)
                    }
                    .onEnded { value in
                        update(at: value.location, center: center, outerR: outerR, innerR: innerR)
                        // After the hour, move on to the minute (as on Android).
                        if phase == .hour {
                            withAnimation(.easeInOut(duration: 0.2)) { phase = .minute }
                        }
                    }
            )
        }
    }

    /// Hand pointing at the selected value (center → knob).
    @ViewBuilder
    private func hand(center: CGPoint, outerR: CGFloat, innerR: CGFloat) -> some View {
        let target = handTarget(outerR: outerR, innerR: innerR)
        let rad = target.angle * .pi / 180
        let knob = CGPoint(
            x: center.x + sin(rad) * target.radius,
            y: center.y - cos(rad) * target.radius
        )

        ZStack {
            Path { p in
                p.move(to: center)
                p.addLine(to: knob)
            }
            .stroke(Color.accentColor, lineWidth: 2)

            Circle()
                .fill(Color.accentColor)
                .frame(width: 8, height: 8)
                .position(center)

            Circle()
                .fill(Color.accentColor.opacity(0.35))
                .frame(width: 38, height: 38)
                .position(knob)
        }
        .allowsHitTesting(false)
    }

    /// One number label on the dial.
    @ViewBuilder
    private func numberLabel(
        text: String,
        index: Int,
        radius: CGFloat,
        center: CGPoint,
        isSelected: Bool,
        isSmall: Bool = false
    ) -> some View {
        let rad = Double(index) * 30 * .pi / 180
        let pos = CGPoint(
            x: center.x + sin(rad) * radius,
            y: center.y - cos(rad) * radius
        )
        Text(text)
            .font(.system(size: isSmall ? 13 : 17, weight: isSelected ? .semibold : .regular, design: .rounded))
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .position(pos)
            .allowsHitTesting(false)
    }

    // MARK: - Geometry helpers

    /// Whether the selected hour is on the inner ring (00, 13…23).
    private var hourIsInner: Bool { hour == 0 || hour >= 13 }

    /// Index on the inner ring (0 = 00, 1 = 13, …, 11 = 23).
    private var innerIndex: Int { hour == 0 ? 0 : hour - 12 }

    /// Index on the outer ring (0 = 12, 1 = 1, …, 11 = 11).
    private var outerIndex: Int { hour == 12 ? 0 : hour }

    /// Angle (degrees) and radius the hand should point to.
    private func handTarget(outerR: CGFloat, innerR: CGFloat) -> (angle: Double, radius: CGFloat) {
        switch phase {
        case .hour:
            return hourIsInner
                ? (Double(innerIndex) * 30, innerR)
                : (Double(outerIndex) * 30, outerR)
        case .minute:
            return (Double(minute) * 6, outerR)
        }
    }

    /// Updates the hour or minute from a touch location.
    private func update(at point: CGPoint, center: CGPoint, outerR: CGFloat, innerR: CGFloat) {
        let dx = point.x - center.x
        let dy = point.y - center.y

        // Angle with 0° pointing up and clockwise positive
        var degrees = atan2(dx, -dy) * 180 / .pi
        if degrees < 0 { degrees += 360 }

        switch phase {
        case .hour:
            let index = Int((degrees / 30).rounded()) % 12
            let distance = hypot(dx, dy)
            let threshold = (outerR + innerR) / 2
            if distance < threshold {
                // Inner ring: 00, 13…23
                hour = (index == 0) ? 0 : index + 12
            } else {
                // Outer ring: 12, 1…11
                hour = (index == 0) ? 12 : index
            }
        case .minute:
            minute = Int((degrees / 6).rounded()) % 60
        }
    }
}
