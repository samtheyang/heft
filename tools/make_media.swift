// Makes test photos and videos of many sizes. Run on a Mac: swift tools/make_media.swift <folder>
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ c: CGContext, _ w: Int, _ h: Int, _ seed: Int, _ step: Double) {
    let hue = Double((seed * 47) % 360) / 360
    let color = { (h: Double, l: Double) in
        CGColor(red: l * (0.5 + 0.5 * cos(6.283 * h)), green: l * (0.5 + 0.5 * cos(6.283 * (h - 0.33))),
                blue: l * (0.5 + 0.5 * cos(6.283 * (h - 0.66))), alpha: 1)
    }
    c.setFillColor(color(hue, 0.7))
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    for i in 0..<6 {
        c.setFillColor(color(hue + 0.08 * Double(i + 1), 1))
        let r = Double(min(w, h)) * (0.12 + 0.05 * Double(i))
        let a = Double(seed + i) + step
        c.fillEllipse(in: CGRect(x: Double(w) * (0.5 + 0.35 * cos(a)) - r, y: Double(h) * (0.5 + 0.35 * sin(a * 1.3)) - r,
                                 width: 2 * r, height: 2 * r))
    }
}

let space = CGColorSpaceCreateDeviceRGB()
for i in 0..<60 {
    let (w, h) = [(1600, 1200), (1200, 1600), (3000, 900), (640, 640), (4000, 3000)][i % 5]
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    draw(c, w, h, i, 0)
    let url = folder.appendingPathComponent(String(format: "photo%02d.jpg", i))
    let out = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
    let date = String(format: "%d:%02d:%02d 10:00:00", 2022 + i % 5, 1 + i % 12, 1 + i % 28)
    var facts: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date]]
    // The newest one was taken at the Golden Gate Bridge. The others do not say where.
    if i == 59 {
        facts[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 37.8199, kCGImagePropertyGPSLatitudeRef: "N",
                                                kCGImagePropertyGPSLongitude: 122.4783, kCGImagePropertyGPSLongitudeRef: "W"] as [CFString: Any]
    }
    CGImageDestinationAddImage(out, c.makeImage()!, facts as CFDictionary)
    precondition(CGImageDestinationFinalize(out))
}

for (i, seconds) in [4, 15, 75].enumerated() {
    let (w, h) = i == 1 ? (720, 1280) : (1280, 720)
    let writer = try AVAssetWriter(outputURL: folder.appendingPathComponent("video\(i).mov"), fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input)
    precondition(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<seconds * 15 {
        while !input.isReadyForMoreMediaData { usleep(1000) }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
        let pixels = made!
        CVPixelBufferLockBaseAddress(pixels, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: w, height: h, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
        draw(c, w, h, 100 + i, Double(frame) / 15)
        CVPixelBufferUnlockBaseAddress(pixels, [])
        adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 15))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    precondition(writer.status == .completed, "\(String(describing: writer.error))")
}
