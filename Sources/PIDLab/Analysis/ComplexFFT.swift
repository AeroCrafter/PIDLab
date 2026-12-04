import Accelerate
import Foundation

/// Thin wrapper around Accelerate's complex DFT so the analysis code can stay
/// in plain `Double` land.
struct ComplexFFT {
    let count: Int
    private var forwardSetup: vDSP_DFT_Setup?
    private var inverseSetup: vDSP_DFT_Setup?

    init?(count: Int) {
        guard count >= 16, count & (count - 1) == 0 else { return nil }
        self.count = count
        forwardSetup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(count), .FORWARD)
        inverseSetup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(count), .INVERSE)
        if forwardSetup == nil || inverseSetup == nil { return nil }
    }

    func forward(real: [Double], imaginary: [Double]) -> (real: [Double], imaginary: [Double]) {
        guard let setup = forwardSetup, real.count == count else {
            return (real, imaginary)
        }
        var inReal = real.map(Float.init)
        var inImag = imaginary.map(Float.init)
        var outReal = [Float](repeating: 0, count: count)
        var outImag = [Float](repeating: 0, count: count)
        vDSP_DFT_Execute(setup, &inReal, &inImag, &outReal, &outImag)
        return (outReal.map(Double.init), outImag.map(Double.init))
    }

    func inverse(real: [Double], imaginary: [Double]) -> (real: [Double], imaginary: [Double]) {
        guard let setup = inverseSetup, real.count == count else {
            return (real, imaginary)
        }
        var inReal = real.map(Float.init)
        var inImag = imaginary.map(Float.init)
        var outReal = [Float](repeating: 0, count: count)
        var outImag = [Float](repeating: 0, count: count)
        vDSP_DFT_Execute(setup, &inReal, &inImag, &outReal, &outImag)
        let scale = 1.0 / Double(count)
        return (outReal.map { Double($0) * scale }, outImag.map { Double($0) * scale })
    }

    func magnitude(re: [Double], im: [Double]) -> [Double] {
        var result = [Double](repeating: 0, count: re.count)
        for i in 0..<re.count {
            result[i] = (re[i] * re[i] + im[i] * im[i]).squareRoot()
        }
        return result
    }
}

enum FFTMath {
    static func hannWindow(count: Int) -> [Double] {
        guard count > 1 else { return [1] }
        return (0..<count).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(count - 1)) }
    }

    static func mean(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    static func standardDeviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let m = mean(values)
        let variance = values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count - 1)
        return variance.squareRoot()
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }
}
