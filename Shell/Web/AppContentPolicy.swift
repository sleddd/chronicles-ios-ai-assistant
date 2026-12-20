import Foundation

/// The page policy for the app's own files: Chronicles' web policy
/// (chronicles/server/src/middleware/security.ts) with `'self'` meaning
/// smith://app. Keep the two in step when Chronicles' list changes.
nonisolated enum AppContentPolicy {
    /// Bedrock regions, as Chronicles' shared `bedrockOrigins()` lists them.
    private static let bedrockRegions = [
        "us-east-1", "us-east-2", "us-west-1", "us-west-2", "us-gov-east-1", "us-gov-west-1",
        "ca-central-1", "ca-west-1", "mx-central-1", "sa-east-1",
        "eu-central-1", "eu-central-2", "eu-west-1", "eu-west-2", "eu-west-3", "eu-north-1",
        "eu-south-1", "eu-south-2",
        "ap-east-1", "ap-east-2", "ap-south-1", "ap-south-2", "ap-northeast-1", "ap-northeast-2",
        "ap-northeast-3", "ap-southeast-1", "ap-southeast-2", "ap-southeast-3", "ap-southeast-4",
        "ap-southeast-5", "ap-southeast-7",
        "me-central-1", "me-south-1", "il-central-1", "af-south-1",
    ]

    private static let connectSources: [String] = {
        var sources = [
            "'self'",
            "https://api.open-meteo.com",
            "https://geocoding-api.open-meteo.com",
            "https://archive-api.open-meteo.com",
            "https://www.googleapis.com/calendar/v3/",
            "https://*.r2.cloudflarestorage.com",
            "https://api.anthropic.com",
            "https://api.openai.com",
            "https://api.elevenlabs.io",
        ]
        for region in bedrockRegions {
            sources.append("https://bedrock.\(region).amazonaws.com")
            sources.append("https://bedrock-runtime.\(region).amazonaws.com")
        }
        sources += [
            "https://openlibrary.org",
            "https://covers.openlibrary.org",
            "https://archive.org",
            "https://*.archive.org",
            "https://itunes.apple.com",
            "https://*.mzstatic.com",
            "https://api.tvmaze.com",
            "https://static.tvmaze.com",
            "https://en.wikipedia.org",
            "https://upload.wikimedia.org",
        ]
        return sources
    }()

    /// The Content-Security-Policy header for every page and file the app serves.
    static let header: String =
        "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
        "font-src 'self'; " +
        "img-src 'self' data: blob:; " +
        "connect-src \(connectSources.joined(separator: " ")); " +
        "frame-ancestors 'none'; base-uri 'self'; form-action 'self'; object-src 'none'; " +
        "require-trusted-types-for 'script'; trusted-types default dompurify 'allow-duplicates'"

    /// Headers sent with every app file, besides its type and length.
    static let fileHeaders: [String: String] = [
        "Content-Security-Policy": header,
        "X-Content-Type-Options": "nosniff",
        "Referrer-Policy": "no-referrer",
        "Cross-Origin-Opener-Policy": "same-origin",
        "Cache-Control": "no-cache",
    ]
}
