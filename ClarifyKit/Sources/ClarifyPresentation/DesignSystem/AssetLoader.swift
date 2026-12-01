import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Clarify Runtime Media & Bundle Resource Loader

/// The app's bundled media: the onboarding's intro video and wipe sound, and the footer's lion badge. Screens draw
/// SF Symbols and Clarify's own artwork, so no image is looked up by name (UF10).
nonisolated public final class AssetLoader: Sendable {
    public static let shared = AssetLoader()

    private init() {}

    public var introVideoURL: URL? {
        Bundle.main.url(forResource: "IntroVideo", withExtension: "mp4")
    }

    public var introWipeSoundURL: URL? {
        Bundle.main.url(forResource: "Wipe", withExtension: "wav")
    }

    /// Vector NSImage of Lucas Vu's Lion mark for the "by [Icon] Lucas" footer badge.
    public static let lucasLionBadgeImage: NSImage? = {
        let badgeSVG = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="85 45 430 470" width="128" height="128">
              <defs>
                <style>
                  .line { fill: none; stroke: #ffffff; stroke-width: 24; stroke-linecap: round; stroke-linejoin: round; }
                  .node { fill: #ffffff; stroke: #ffffff; stroke-width: 12; }
                </style>
              </defs>
              <path class="line" d="M 300 175 L 300 95 L 260 65 L 210 65 L 170 105 L 240 105 L 300 175 L 360 105 L 430 105 L 390 65 L 340 65 L 300 95" />
              <path class="line" d="M 260 65 L 300 175 L 340 65" />
              <path class="line" d="M 240 155 L 205 125 L 160 125 C 140 125 138 155 158 185" />
              <path class="line" d="M 360 155 L 395 125 L 440 125 C 460 125 462 155 442 185" />
              <path class="line" d="M 250 155 L 195 155 L 105 245 L 195 335" />
              <path class="line" d="M 350 155 L 405 155 L 495 245 L 405 335" />
              <path class="line" d="M 215 180 L 148 245 L 185 282" />
              <path class="line" d="M 385 180 L 452 245 L 415 282" />
              <path class="line" d="M 228 195 L 214 195 C 204 195 204 207 204 220 C 204 233 194 240 184 240 C 194 240 204 247 204 260 C 204 273 204 285 214 285 L 228 285" />
              <path class="line" d="M 372 195 L 386 195 C 396 195 396 207 396 220 C 396 233 406 240 416 240 C 406 240 396 247 396 260 C 396 273 396 285 386 285 L 372 285" />
              <path class="line" d="M 165 305 L 165 370 L 245 450 L 300 495 L 355 450 L 435 370 L 435 305" />
              <path class="line" d="M 200 340 L 200 380 L 245 425 L 245 360" />
              <path class="line" d="M 400 340 L 400 380 L 355 425 L 355 360" />
              <path class="line" d="M 272 385 L 272 445 L 300 470 L 328 445 L 328 385" />
              <path class="line" d="M 300 385 L 300 495" />
              <path class="line" d="M 235 212 Q 258 198 276 218 Q 258 230 240 220 Z" />
              <path class="line" d="M 365 212 Q 342 198 324 218 Q 342 230 360 220 Z" />
              <path class="line" d="M 276 218 L 283 242 L 275 272" />
              <path class="line" d="M 324 218 L 317 242 L 325 272" />
              <path class="line" d="M 268 285 C 282 278 318 278 332 285 L 316 306 L 300 318 L 284 306 Z" />
              <path class="line" d="M 255 262 L 240 302 L 252 336 C 268 348 286 342 300 326 C 314 342 332 348 348 336 L 360 302 L 345 262" />
              <path class="line" d="M 262 342 L 268 368 L 300 392 L 332 368 L 338 342" />
              <circle class="node" cx="185" cy="282" r="7" />
              <circle class="node" cx="415" cy="282" r="7" />
              <circle class="node" cx="195" cy="335" r="7" />
              <circle class="node" cx="405" cy="335" r="7" />
              <circle class="node" cx="245" cy="360" r="7" />
              <circle class="node" cx="355" cy="360" r="7" />
            </svg>
            """
        guard let data = badgeSVG.data(using: .utf8) else { return nil }
        return NSImage(data: data)
    }()
}
