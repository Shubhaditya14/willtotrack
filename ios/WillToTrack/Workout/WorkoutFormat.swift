import Foundation
import WillToTrackModels

/// Number and time formatting shared by the workout screens.
enum WorkoutFormat {
    /// "60", "62.5" (no grouping, up to 2 decimals).
    static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    /// Parses what I typed; accepts "62.5" and "62,5".
    static func parse(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    /// "3:00", "Off".
    static func rest(_ seconds: Int) -> String {
        seconds == 0 ? "Off" : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// "52 min", "1 h 05 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? String(format: "%d h %02d min", minutes / 60, minutes % 60) : "\(minutes) min"
    }

    /// "4,230 kg".
    static func volume(_ kg: Double) -> String {
        "\(Int(kg.rounded()).formatted()) kg"
    }

    static func rpe(_ value: Double) -> String {
        number(value)
    }

    /// One set as text: "60 kg × 8", "−20 kg × 8", "45 s", "× 12" (bodyweight).
    static func set(weightKg: Double?, reps: Int?, durationSeconds: Double?,
                    tracking: ExerciseTracking) -> String {
        if tracking == .duration {
            return durationSeconds.map { "\(number($0)) s" } ?? "–"
        }
        let weight = weightKg.map { $0 < 0 ? "−\(number(-$0)) kg" : "\(number($0)) kg" }
        switch (weight, reps) {
        case let (w?, r?): return "\(w) × \(r)"
        case let (w?, nil): return w
        case let (nil, r?): return "× \(r)"
        case (nil, nil): return "–"
        }
    }

    static func previous(_ set: PreviousSet?, tracking: ExerciseTracking) -> String {
        guard let set else { return "–" }
        return Self.set(weightKg: set.weightKg, reps: set.reps, durationSeconds: set.durationSeconds,
                        tracking: tracking)
    }

    static func setNumbers(_ sets: [SetLog]) -> [String] {
        var working = 0
        return sets.map { set in
            if let badge = set.setType.badge, set.setType == .warmup { return badge }
            working += 1
            return set.setType.badge ?? "\(working)"
        }
    }

    /// Foster's modified CR-10 scale labels.
    static func cr10Label(_ value: Int) -> String {
        switch value {
        case 0: "Rest"
        case 1: "Very, very easy"
        case 2: "Easy"
        case 3: "Moderate"
        case 4: "Somewhat hard"
        case 5, 6: "Hard"
        case 7, 8, 9: "Very hard"
        default: "Maximal"
        }
    }
}
