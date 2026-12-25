import Accelerate
import Foundation

/// Turns the last moment of music into what a picture can follow: four band levels that rise
/// fast and fall slowly, and a pulse on every bass hit.
struct SceneMeter {
    static let window = 1024
    /// Bass, low mids, mids, highs, in hertz.
    private static let edges: [Double] = [40, 160, 500, 2000, 5500]
    /// Below this a band is silence, not a quiet passage to be blown up to full scale.
    private static let silence: Float = 0.0006
    private static let attack: Float = 0.03
    private static let release: Float = 0.28
    private static let pulseFall: Float = 0.24
    /// How long a loud moment keeps setting the scale, so quiet songs move as much as loud ones.
    private static let memory: Float = 9

    private(set) var levels = SIMD4<Float>(repeating: 0)
    private(set) var pulse: Float = 0
    private var loudest = SIMD4<Float>(repeating: SceneMeter.silence * 4)
    private var bassFloor: Float = 0
    /// One hit is one pulse, however long the note is held.
    private var armed = true

    mutating func update(_ samples: [Float], sampleRate: Double, elapsed: Float) {
        let heard = Self.bands(samples, sampleRate: sampleRate)
        for band in 0..<4 {
            loudest[band] = max(heard[band], loudest[band] * exp(-elapsed / Self.memory), Self.silence * 4)
            let target = heard[band] < Self.silence ? 0 : pow(heard[band] / loudest[band], 0.8)
            let speed = target > levels[band] ? Self.attack : Self.release
            levels[band] += (target - levels[band]) * (1 - exp(-elapsed / speed))
        }
        pulse *= exp(-elapsed / Self.pulseFall)
        let rise = levels[0] - bassFloor
        if rise > 0.22, armed {
            pulse = 1
            armed = false
        } else if rise < 0.05 {
            armed = true
        }
        bassFloor += (levels[0] - bassFloor) * (1 - exp(-elapsed / 0.18))
    }

    private static let log2n = vDSP_Length(10)
    private static let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
    private static let hann: [Float] = {
        var hann = [Float](repeating: 0, count: window)
        vDSP_hann_window(&hann, vDSP_Length(window), Int32(vDSP_HANN_NORM))
        return hann
    }()

    /// The amplitude in each band of the newest `window` samples.
    private static func bands(_ samples: [Float], sampleRate: Double) -> SIMD4<Float> {
        guard samples.count >= window, sampleRate > 0 else { return .zero }
        var frame = [Float](samples.suffix(window))
        vDSP_vmul(frame, 1, hann, 1, &frame, 1, vDSP_Length(window))
        var real = [Float](repeating: 0, count: window / 2)
        var imaginary = real
        var power = real
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                frame.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(window / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(window / 2))
            }
        }
        let bins = edges.map { min(window / 2, max(1, Int(($0 / sampleRate * Double(window)).rounded()))) }
        var result = SIMD4<Float>(repeating: 0)
        for band in 0..<4 where bins[band + 1] > bins[band] {
            result[band] = sqrt(power[bins[band]..<bins[band + 1]].reduce(0, +)) / Float(window)
        }
        return result
    }
}
