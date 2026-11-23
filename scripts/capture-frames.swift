// Captures a window's frames as the window server shows them (ScreenCaptureKit), every frame up to the rate asked,
// each a JPEG named by its time in ms: f0001234567.jpg. Only frames with new content are written (an idle window
// repeats the last), so the gaps between names are the gaps on screen. scripts/motion-capture.sh drives it.
//
//   capture-frames WINDOW-ID OUT-DIR SECONDS [FPS] [SCALE] [WIDTH]
//
// FPS defaults to 60, SCALE to 1 (the window's points; 0.5 for smaller files). WIDTH, if given, waits for the window
// to be that wide before starting: a snapshot step sets its window's size as it begins.
import AppKit
import CoreImage
import Foundation
import ScreenCaptureKit

final class Sink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let dir: String
    let context = CIContext()
    let queue = DispatchQueue(label: "encode", attributes: .concurrent)
    let group = DispatchGroup()
    var count = 0
    init(dir: String) { self.dir = dir }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = buffer.imageBuffer else { return }
        // (Only complete frames: idle and blank ones carry nothing new.)
        if let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]])?.first,
            let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw), status != .complete { return }
        let ms = Int((CMSampleBufferGetPresentationTimeStamp(buffer).seconds * 1000).rounded())
        count += 1
        let image = CIImage(cvPixelBuffer: pixels)
        let path = String(format: "%@/f%010d.jpg", dir, ms)
        group.enter()
        queue.async { [context, group] in
            let quality = [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8]
            if let data = context.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                     options: quality) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
            group.leave()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        FileHandle.standardError.write(Data("stopped: \(error)\n".utf8))
    }
}

// (A connection to the window server, which ScreenCaptureKit needs in a command of its own.)
_ = NSApplication.shared
let args = CommandLine.arguments
guard args.count >= 4, let windowID = UInt32(args[1]), let seconds = Double(args[3]) else {
    FileHandle.standardError.write(Data("usage: capture-frames WINDOW-ID OUT-DIR SECONDS [FPS] [SCALE] [WIDTH]\n".utf8))
    exit(2)
}
let dir = args[2]
let fps = args.count > 4 ? Int32(args[4]) ?? 60 : 60
let scale = args.count > 5 ? Double(args[5]) ?? 1 : 1
let width = args.count > 6 ? Double(args[6]) ?? 0 : 0
try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

let done = DispatchSemaphore(value: 0)
Task {
    do {
        var found: SCWindow?
        for _ in 0 ..< 100 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            found = content.windows.first { $0.windowID == windowID }
            if let found, width == 0 || abs(found.frame.width - width) < 1 { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        guard let window = found else {
            FileHandle.standardError.write(Data("no such window\n".utf8))
            exit(1)
        }
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        config.queueDepth = 8
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        let sink = Sink(dir: dir)
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: config,
                              delegate: sink)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
        try await stream.startCapture()
        try await Task.sleep(for: .seconds(seconds))
        try await stream.stopCapture()
        // (The last frames' files written; not on the main queue, which done.wait() below holds.)
        await withCheckedContinuation { finished in sink.group.notify(queue: .global()) { finished.resume() } }
        print("\(sink.count) frames")
    } catch {
        FileHandle.standardError.write(Data("failed: \(error)\n".utf8))
        exit(1)
    }
    done.signal()
}
done.wait()
