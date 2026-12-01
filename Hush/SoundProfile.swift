import Foundation

struct ToneBand: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var subtitle: String
    var frequency: Double
    var frequencyMin: Double
    var frequencyMax: Double
    var gain: Double
    var gainMin: Double = -12
    var gainMax: Double = 24
    var bandwidth: Double = 1

    mutating func validate() {
        frequencyMin = frequencyMin.finiteClamped(20...17_900, fallback: 20)
        frequencyMax = frequencyMax.finiteClamped((frequencyMin + 10)...18_000, fallback: 18_000)
        frequency = frequency.finiteClamped(frequencyMin...frequencyMax, fallback: frequencyMin)
        gainMin = gainMin.finiteClamped(-18...(-0.5), fallback: -12)
        gainMax = gainMax.finiteClamped(0...24, fallback: 24)
        gain = gain.finiteClamped(gainMin...gainMax, fallback: 0)
        bandwidth = bandwidth.finiteClamped(0.1...4, fallback: 1)
    }
}

enum ReverbSpace: String, Codable, CaseIterable, Identifiable {
    case room, hall, concertHall
    var id: String { rawValue }
    var title: String { switch self { case .room: return "Room"; case .hall: return "Hall"; case .concertHall: return "Concert Hall" } }
    var suggestedMix: Double { switch self { case .room: return 25; case .hall: return 37.5; case .concertHall: return 50 } }
    var tailSeconds: Double { switch self { case .room: return 2; case .hall: return 4; case .concertHall: return 6 } }
}

struct SoundProfile: Codable, Equatable {
    var bands: [ToneBand] = [
        ToneBand(id: "warmth", title: "Warmth", subtitle: "Body & low-end texture", frequency: 160, frequencyMin: 60, frequencyMax: 500, gain: 1.5),
        ToneBand(id: "detail", title: "Treble boost", subtitle: "quieter voices with fine detail", frequency: 2500, frequencyMin: 600, frequencyMax: 6000, gain: 2),
        ToneBand(id: "softness", title: "Ambiance crispness", subtitle: "Brightness & crisp edges", frequency: 7500, frequencyMin: 3000, frequencyMax: 16_000, gain: -3)
    ]
    var rumbleEnabled = true
    var rumbleFrequency: Double = 45
    var rumbleMin: Double = 20
    var rumbleMax: Double = 180
    var ambience: Double = 4
    var ambienceMax: Double = 50
    var reverbSpace: ReverbSpace = .room
    var echoAmount: Double = 0
    var echoDelay: Double = 0.25
    var echoFeedback: Double = 25
    var outputDB: Double = -6

    var pitchSemitones: Double = 0
    var playbackRate: Double = 1
    var holdSpeedWhenPitchChanges = true
    var holdPitchWhenSpeedChanges = true
    var schemaVersion = 4

    init() {}

    enum CodingKeys: String, CodingKey {
        case bands, rumbleEnabled, rumbleFrequency, rumbleMin, rumbleMax
        case ambience, ambienceMax, outputDB, pitchSemitones, playbackRate
        case reverbSpace, echoAmount, echoDelay, echoFeedback
        case holdSpeedWhenPitchChanges, holdPitchWhenSpeedChanges, schemaVersion
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bands = try c.decodeIfPresent([ToneBand].self, forKey: .bands) ?? bands
        rumbleEnabled = try c.decodeIfPresent(Bool.self, forKey: .rumbleEnabled) ?? rumbleEnabled
        rumbleFrequency = try c.decodeIfPresent(Double.self, forKey: .rumbleFrequency) ?? rumbleFrequency
        rumbleMin = try c.decodeIfPresent(Double.self, forKey: .rumbleMin) ?? rumbleMin
        rumbleMax = try c.decodeIfPresent(Double.self, forKey: .rumbleMax) ?? rumbleMax
        ambience = try c.decodeIfPresent(Double.self, forKey: .ambience) ?? ambience
        ambienceMax = try c.decodeIfPresent(Double.self, forKey: .ambienceMax) ?? ambienceMax
        reverbSpace = try c.decodeIfPresent(ReverbSpace.self, forKey: .reverbSpace) ?? .room
        echoAmount = try c.decodeIfPresent(Double.self, forKey: .echoAmount) ?? 0
        echoDelay = try c.decodeIfPresent(Double.self, forKey: .echoDelay) ?? 0.25
        echoFeedback = try c.decodeIfPresent(Double.self, forKey: .echoFeedback) ?? 25
        outputDB = try c.decodeIfPresent(Double.self, forKey: .outputDB) ?? outputDB
        pitchSemitones = try c.decodeIfPresent(Double.self, forKey: .pitchSemitones) ?? 0
        playbackRate = try c.decodeIfPresent(Double.self, forKey: .playbackRate) ?? 1
        holdSpeedWhenPitchChanges = try c.decodeIfPresent(Bool.self, forKey: .holdSpeedWhenPitchChanges) ?? true
        holdPitchWhenSpeedChanges = try c.decodeIfPresent(Bool.self, forKey: .holdPitchWhenSpeedChanges) ?? true
        if (try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1) < 2 {
            // Expand existing profiles and saved presets without changing their sound.
            for i in bands.indices { bands[i].gainMax = 24 }
        }
        if (try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1) < 3 { ambienceMax = 100 }
        if (try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1) < 4 { ambienceMax = min(50, ambienceMax) }
        validate()
    }

    mutating func setPitch(_ value: Double) {
        let requested = value.finiteClamped(-12...12, fallback: 0)
        if holdSpeedWhenPitchChanges { pitchSemitones = requested }
        else {
            let rate = (playbackRate * pow(2, (requested - pitchSemitones) / 12)).finiteClamped(0.5...2, fallback: 1)
            pitchSemitones += 12 * log2(rate / playbackRate)
            playbackRate = rate
        }
        validate()
    }

    mutating func setSpeed(_ value: Double) {
        let requested = value.finiteClamped(0.5...2, fallback: 1)
        if holdPitchWhenSpeedChanges { playbackRate = requested }
        else {
            let pitch = (pitchSemitones + 12 * log2(requested / playbackRate)).finiteClamped(-12...12, fallback: 0)
            playbackRate *= pow(2, (pitch - pitchSemitones) / 12)
            pitchSemitones = pitch
        }
        validate()
    }

    mutating func selectSpace(_ space: ReverbSpace) {
        reverbSpace = space
        ambience = min(ambienceMax, space.suggestedMix)
    }

    var effectTailSeconds: Double {
        let reverbTail = ambience > 0 ? reverbSpace.tailSeconds : 0
        guard echoAmount > 0 else { return reverbTail }
        let repeats = echoFeedback > 0 ? ceil(log(0.001) / log(echoFeedback / 100)) + 1 : 1
        return reverbTail + echoDelay * repeats
    }

    static let defaults = SoundProfile()
    var headroomDB: Double { bands.reduce(0) { $0 + max(0, $1.gain) } }

    mutating func validate() {
        // A stable three-band topology is required by the audio graph.
        if bands.map(\.id) != Self.defaults.bands.map(\.id) { bands = Self.defaults.bands }
        for index in bands.indices {
            bands[index].title = Self.defaults.bands[index].title
            bands[index].subtitle = Self.defaults.bands[index].subtitle
            bands[index].validate()
        }
        pitchSemitones = pitchSemitones.finiteClamped(-12...12, fallback: 0)
        playbackRate = playbackRate.finiteClamped(0.5...2, fallback: 1)
        rumbleMin = rumbleMin.finiteClamped(20...190, fallback: 20)
        rumbleMax = rumbleMax.finiteClamped((rumbleMin + 10)...300, fallback: 180)
        rumbleFrequency = rumbleFrequency.finiteClamped(rumbleMin...rumbleMax, fallback: 45)
        ambienceMax = ambienceMax.finiteClamped(1...50, fallback: 50)
        echoAmount = echoAmount.finiteClamped(0...100, fallback: 0)
        echoDelay = echoDelay.finiteClamped(0.05...1, fallback: 0.25)
        echoFeedback = echoFeedback.finiteClamped(0...70, fallback: 25)
        ambience = ambience.finiteClamped(0...ambienceMax, fallback: 4)
        outputDB = outputDB.finiteClamped(-24...0, fallback: -6)
    }

    mutating func apply(_ preset: FactoryPreset) {
        for index in bands.indices {
            bands[index].gain = preset.gains[index]
            bands[index].frequency = preset.frequencies[index]
        }
        ambience = preset.ambience
        reverbSpace = .room
        echoAmount = 0
        pitchSemitones = preset.pitch
        playbackRate = preset.speed
        validate()
    }
}

struct FactoryPreset: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let detail: String
    let gains: [Double]
    let ambience: Double
    var pitch: Double = 0
    var speed: Double = 1
    var frequencies: [Double] = [160, 2500, 7500]
    static let all: [FactoryPreset] = [
        .init(id: "lowSlow", title: "Low & Slow", symbol: "tortoise", detail: "Warm voices · 0.80×", gains: [3, 1, -3], ambience: 0, pitch: -2, speed: 0.8),
        .init(id: "lowNormal", title: "Low & Normal", symbol: "waveform", detail: "Lower voices · 1×", gains: [3, 1.5, -2], ambience: 0, pitch: -2),
        .init(id: "fastCrisp", title: "Fast & Crisp", symbol: "hare", detail: "Clear voices · 1.50×", gains: [-2, 3, 1.5], ambience: 0, speed: 1.5),
        .init(id: "richBass", title: "Rich bass", symbol: "speaker.wave.2", detail: "Deep, full low end", gains: [6, 0, -1], ambience: 0),
        .init(id: "tenor", title: "Elevated tenor", symbol: "music.mic", detail: "Lift vocal presence", gains: [1, 4, 1], ambience: 2, frequencies: [160, 1200, 7500]),
        .init(id: "highLow", title: "High & Low", symbol: "waveform.path", detail: "Bass & treble · less mid", gains: [4, -5, 4], ambience: 0, frequencies: [160, 1200, 7500]),
        .init(id: "calm", title: "Calm", symbol: "moon", detail: "Warm & mellow · 0.90×", gains: [2, -2, -5], ambience: 8, speed: 0.9),
        .init(id: "focused", title: "Focused", symbol: "scope", detail: "Clear & direct · 1×", gains: [-1.5, 2.5, -1], ambience: 0),
        .init(id: "asmr", title: "ASMR", symbol: "ear", detail: "Intimate & detailed · 1×", gains: [1.5, 2, -3], ambience: 4)
    ]
}

struct SavedPreset: Codable, Identifiable {
    var id = UUID()
    var name: String
    var profile: SoundProfile
}

struct Recording: Codable, Identifiable {
    var id = UUID()
    var fileName: String
    var title: String
    var duration: Double
    var channels: Int
    var sampleRate: Double
    var waveform: [Float]
    var importedAt = Date()
}

extension Double {
    func finiteClamped(_ range: ClosedRange<Double>, fallback: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, isFinite ? self : fallback))
    }
    var clock: String {
        let seconds = max(0, Int(isFinite ? self : 0))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
    var hertz: String { self >= 1000 ? String(format: "%.1f kHz", self / 1000) : String(format: "%.0f Hz", self) }
    var decibels: String { String(format: "%+.1f dB", self) }
}
