import Vision
import CoreImage

actor ProctorEngine {
    private var lastFrameHash: Int = 0
    private var staticFrameCount: Int = 0
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private let ciContext = CIContext()
    private let brightnessFilter = CIFilter(name: "CIAreaAverage")!

    func analyzeFrame(_ pixelBuffer: CVPixelBuffer) -> [ProctorAlert] {
        var alerts: [ProctorAlert] = []

        // 1. Face detection
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try? handler.perform([faceRequest])

        let faces = faceRequest.results ?? []
        if faces.count > 1 {
            alerts.append(.multipleFaces(count: faces.count))
        } else if faces.isEmpty {
            alerts.append(.noFaceDetected)
        }

        // 2. Brightness check
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        brightnessFilter.setValue(ciImage, forKey: kCIInputImageKey)
        brightnessFilter.setValue(CIVector(cgRect: extent), forKey: "inputExtent")
        if let outputImage = brightnessFilter.outputImage {
            var bitmap = [UInt8](repeating: 0, count: 4)
            ciContext.render(outputImage, toBitmap: &bitmap, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            let brightness = (Float(bitmap[0]) + Float(bitmap[1]) + Float(bitmap[2])) / (3 * 255)
            if brightness < 0.1 {
                alerts.append(.darkCamera)
            }
        }

        // 3. Static frame detection (simple hash comparison)
        let currentHash = pixelBuffer.hashValue
        if currentHash == lastFrameHash {
            staticFrameCount += 1
            if staticFrameCount > 5 {
                alerts.append(.staticFrame)
            }
        } else {
            staticFrameCount = 0
        }
        lastFrameHash = currentHash

        return alerts
    }
}
