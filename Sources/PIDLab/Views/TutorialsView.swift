import SwiftUI

struct TutorialLesson: Identifiable {
    struct Section: Identifiable {
        var id = UUID()
        var heading: String
        var body: String
        var bullets: [String] = []
    }

    var id = UUID()
    var title: String
    var summary: String
    var level: String
    var minutes: Int
    var icon: String
    var sections: [Section]
}

struct TutorialsView: View {
    @State private var selected: UUID?

    private let lessons = TutorialLibrary.lessons

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Tutorials")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text("The short version of everything PID Lab measures, without the folklore.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 16) {
                lessonList
                    .frame(width: 268)

                ScrollView {
                    if let lesson = lessons.first(where: { $0.id == selected }) ?? lessons.first {
                        lessonContent(lesson)
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .padding(26)
        .onAppear {
            if selected == nil { selected = lessons.first?.id }
        }
    }

    private var lessonList: some View {
        GlassPanel(padding: 10) {
            VStack(spacing: 4) {
                ForEach(lessons) { lesson in
                    let isSelected = (selected ?? lessons.first?.id) == lesson.id
                    Button {
                        selected = lesson.id
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: lesson.icon)
                                .font(.system(size: 11))
                                .foregroundStyle(isSelected ? Theme.accent : .secondary)
                                .frame(width: 16)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lesson.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Text("\(lesson.level) · \(lesson.minutes) min")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? Theme.accent.opacity(0.09) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func lessonContent(_ lesson: TutorialLesson) -> some View {
        GlassPanel(padding: 26) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    Text(lesson.level.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.7)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.accent.opacity(0.14), in: Capsule())
                        .foregroundStyle(Theme.accent)
                    Text("\(lesson.minutes) min read")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(lesson.title)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Text(lesson.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach(lesson.sections) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.heading)
                            .font(.system(size: 13, weight: .semibold))
                        Text(section.body)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)

                        if !section.bullets.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(section.bullets, id: \.self) { bullet in
                                    HStack(alignment: .top, spacing: 8) {
                                        Circle()
                                            .fill(Theme.accent.opacity(0.75))
                                            .frame(width: 4, height: 4)
                                            .padding(.top, 7)
                                        Text(bullet)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

enum TutorialLibrary {
    static let lessons: [TutorialLesson] = [
        TutorialLesson(
            title: "Record a useful blackbox log",
            summary: "A log is only as good as the flight that produced it. Five minutes of setup saves an hour of guessing.",
            level: "Basics",
            minutes: 4,
            icon: "record.circle",
            sections: [
                .init(
                    heading: "Enable the right fields",
                    body: "Betaflight 4.3 and newer log setpoint, gyro, motors and PID terms by default. If you fly an older build, update the firmware or enable the debug fields you need before recording.",
                    bullets: [
                        "Set the blackbox device to the SD card, not serial, unless you have lots of flash.",
                        "Use at least a 1 kHz PID loop; 2–4 kHz is better for spectrum work.",
                        "Leave RPM filtering on if your ESCs support bidirectional DShot."
                    ]
                ),
                .init(
                    heading: "Fly a deliberate test",
                    body: "Hover logs are weak for step response because the setpoint barely moves. A good test flight has three parts: a 15 second hover, a series of sharp roll and pitch taps, and a few throttle punches to expose prop wash.",
                    bullets: [
                        "Do your taps from a stable hover, one axis at a time.",
                        "Keep the same rates and battery voltage between runs.",
                        "Avoid long slow cruising sections; they only add noise to the analysis."
                    ]
                ),
                .init(
                    heading: "Copy the file",
                    body: "Power down before removing the SD card. Copy the .bbl or .bfl file into PID Lab with the Import button, or drag it straight onto the window. Everything is decoded on this Mac."
                )
            ]
        ),
        TutorialLesson(
            title: "Read a gyro spectrum",
            summary: "The spectrum is a picture of every vibration reaching the gyro, sorted by frequency.",
            level: "Basics",
            minutes: 5,
            icon: "waveform",
            sections: [
                .init(
                    heading: "What the axes mean",
                    body: "The horizontal axis is frequency in hertz. The vertical axis is level in decibels relative to 1 °/s of gyro rate. A taller peak means more energy at that frequency.",
                    bullets: [
                        "Below 20 Hz: pilot input and slow wobble.",
                        "20–90 Hz: prop wash and frame flex.",
                        "90–250 Hz: motor/prop harmonics and frame resonance.",
                        "Above 250 Hz: motor electrical noise, often at multiples of RPM."
                    ]
                ),
                .init(
                    heading: "Noise floor versus peaks",
                    body: "The flat part of the curve is the noise floor. A healthy quad has a low floor and only narrow peaks that the dynamic notch can chase. A raised floor across the whole band usually points to a mechanical problem, not a tuning problem.",
                    bullets: [
                        "PID Lab reports broadband noise above 120 Hz in °/s RMS.",
                        "A peak 6–8 dB above its neighbourhood is worth investigating.",
                        "Peaks that move with throttle are motor related."
                    ]
                ),
                .init(
                    heading: "Try it",
                    body: "Open the Analyzer, pick Roll, and compare the peak list with the physical build. A 140 Hz peak on a 5-inch quad is often a soft-mounted stack or a flexible arm."
                )
            ]
        ),
        TutorialLesson(
            title: "Filters, notches and delay",
            summary: "Filtering trades noise for delay. The goal is the least filtering that keeps the motors cool.",
            level: "Intermediate",
            minutes: 6,
            icon: "line.3.horizontal.decrease",
            sections: [
                .init(
                    heading: "Lowpass filters",
                    body: "The gyro lowpass removes high frequency energy from the rate signal. Every extra hertz of attenuation adds phase delay, which shows up as a slower step response.",
                    bullets: [
                        "Start with the Betaflight defaults for your firmware version.",
                        "Lower the cutoff only when the measured noise is genuinely high.",
                        "Two cascaded lowpasses are not twice as good; they mainly add delay."
                    ]
                ),
                .init(
                    heading: "Dynamic notch",
                    body: "A dynamic notch follows the loudest peak of the spectrum in real time. It is surgical when the range is narrow and the Q is high. PID Lab suggests a range around the strongest measured resonance.",
                    bullets: [
                        "Narrow the min/max range to the region where peaks actually appear.",
                        "Raise Q when the peak is sharp; lower it when the peak drifts.",
                        "RPM filtering replaces much of the work of manual notches."
                    ]
                ),
                .init(
                    heading: "The rule of thumb",
                    body: "Fix the mechanical source first: balanced props, tight motors, soft-mounted flight controller. Then filter. A filter cannot repair a bent motor bell."
                )
            ]
        ),
        TutorialLesson(
            title: "Step response and overshoot",
            summary: "How fast the quad follows a stick input, and how much it overshoots before settling.",
            level: "Intermediate",
            minutes: 5,
            icon: "arrow.up.right",
            sections: [
                .init(
                    heading: "Reading the curve",
                    body: "PID Lab reconstructs the response by comparing setpoint with gyro. A perfect response would reach 1.0 instantly and stay there. Real quads rise over 20–60 ms and may overshoot before settling.",
                    bullets: [
                        "Rise time: time to reach 90% of the target.",
                        "Overshoot: how far past the target the quad swings.",
                        "Latency: time to the first 10% of the response."
                    ]
                ),
                .init(
                    heading: "What good looks like",
                    body: "For freestyle, 10–25% overshoot with a 25–45 ms rise time feels crisp without ringing. Zero overshoot often feels soft. More than 30% usually means P is too high or D is too low.",
                    bullets: [
                        "Overshoot on all axes: reduce P slightly or raise D.",
                        "Slow rise with low noise: raise P a little.",
                        "Ringing after the peak: raise D or lower the D-term filter cutoff."
                    ]
                ),
                .init(
                    heading: "Low confidence warnings",
                    body: "If the flight had almost no stick movement, the estimate is noisy. PID Lab marks those curves as low confidence instead of pretending the numbers are precise."
                )
            ]
        ),
        TutorialLesson(
            title: "PID terms on a quad",
            summary: "P pushes, I remembers, D damps, and feedforward anticipates. Each one leaves a different fingerprint.",
            level: "Intermediate",
            minutes: 6,
            icon: "slider.horizontal.3",
            sections: [
                .init(
                    heading: "P: the spring",
                    body: "P responds to the current error. More P means a faster rise and a stronger return to level, but too much produces overshoot and oscillation.",
                    bullets: [
                        "High P: fast, snappy, overshoots.",
                        "Low P: soft, slow, drifts in the wind."
                    ]
                ),
                .init(
                    heading: "I: the memory",
                    body: "I accumulates error over time and removes steady offsets, like a constant wind or an unbalanced frame. Too much I causes slow oscillations and a bouncy feel after flips.",
                    bullets: [
                        "Raise I if the quad sags in sustained turns.",
                        "Lower I if the quad keeps rocking after a stop."
                    ]
                ),
                .init(
                    heading: "D: the shock absorber",
                    body: "D reacts to how fast the error is changing. It damps overshoot and suppresses prop wash, but amplifies gyro noise, which is why D-term filtering matters.",
                    bullets: [
                        "Raise D carefully when the step response rings.",
                        "Hot motors after a D increase are a warning sign.",
                        "Yaw D is usually zero on modern Betaflight."
                    ]
                ),
                .init(
                    heading: "Feedforward: the prediction",
                    body: "Feedforward pushes the motors based on stick acceleration, before the error even appears. It makes the quad feel connected, and it does not add overshoot the way P does. When in doubt, tune feedforward before adding more P."
                )
            ]
        ),
        TutorialLesson(
            title: "Prop wash, resonance and vibration",
            summary: "Most 'bad tunes' are mechanical. Learn to tell the difference before you touch a slider.",
            level: "Advanced",
            minutes: 5,
            icon: "wind",
            sections: [
                .init(
                    heading: "Prop wash",
                    body: "Prop wash appears when the quad flies through its own turbulent air, usually in descents or quick throttle chops. In the spectrum it lives between 25 and 90 Hz and shows up as a broad hump.",
                    bullets: [
                        "Raise idle a little to keep the props loaded.",
                        "A small D increase helps; too much heats motors.",
                        "Practice clean descents to reduce the turbulence itself."
                    ]
                ),
                .init(
                    heading: "Resonance",
                    body: "A resonance is a narrow, stable peak that barely moves with throttle. It comes from the frame, arms, stack or camera mount. It is best fixed mechanically, then handled with a narrow dynamic notch.",
                    bullets: [
                        "Tap the frame and listen for a ringing sound.",
                        "Check that the stack screws are tight but not crushing the grommets.",
                        "A soft-mount that is too soft can create its own low frequency mode."
                    ]
                ),
                .init(
                    heading: "When to stop tuning",
                    body: "If the spectrum is clean, the step response settles, motors come down cool and the quad feels predictable, you are done. Chasing the last 2% usually makes the tune worse."
                )
            ]
        )
    ]
}
