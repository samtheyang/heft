import Foundation

/// The kind iOS gave an item when it was made. An item can be several of these, such as a selfie
/// that is also a Live Photo. The first match in this order is the one it is grouped under.
enum MediaCategory: UInt8, CaseIterable {
    case screenshot, screenRecording, slowMotion, timelapse, cinematic
    case panorama, animated, burst, selfie, portrait, livePhoto
    case video, photo

    var title: String {
        switch self {
        case .screenshot: return "Screenshots"
        case .screenRecording: return "Screen Recordings"
        case .slowMotion: return "Slo-mo"
        case .timelapse: return "Time-lapse"
        case .cinematic: return "Cinematic"
        case .panorama: return "Panoramas"
        case .animated: return "Animated"
        case .burst: return "Bursts"
        case .selfie: return "Selfies"
        case .portrait: return "Portrait"
        case .livePhoto: return "Live Photos"
        case .video: return "Other Videos"
        case .photo: return "Other Photos"
        }
    }
}
