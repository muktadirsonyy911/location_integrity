import Foundation

#if canImport(CoreLocation)
    import CoreLocation
#endif

/// A latitude/longitude pair in decimal degrees (WGS84).
public struct GeoCoordinate: Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// JSON form: `{"lat": ..., "lng": ...}`.
    public func jsonObject() -> [String: Any] { ["lat": latitude, "lng": longitude] }
}

/// One location fix to be verified.
///
/// This library does not fetch locations itself. Build a sample from the
/// location you already have, for example with ``init(location:)`` for a
/// `CLLocation`.
public struct LocationSample: Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    /// When the fix was taken, in whole milliseconds since 1970. All time
    /// arithmetic uses milliseconds so results match the other platforms.
    public var timestampMillis: Int64
    /// Horizontal accuracy radius in meters, or `nil` when unknown.
    public var accuracy: Double?
    /// Whether the platform reported a simulated location, or `nil` when unknown.
    public var isMocked: Bool?
    /// Speed in meters per second measured by the platform, or `nil`. Leave
    /// it `nil` unless it was really measured.
    public var speed: Double?

    public init(
        latitude: Double,
        longitude: Double,
        timestamp: Date,
        accuracy: Double? = nil,
        isMocked: Bool? = nil,
        speed: Double? = nil
    ) {
        self.init(
            latitude: latitude, longitude: longitude,
            timestampMillis: Int64((timestamp.timeIntervalSince1970 * 1000).rounded()),
            accuracy: accuracy, isMocked: isMocked, speed: speed)
    }

    public init(
        latitude: Double,
        longitude: Double,
        timestampMillis: Int64,
        accuracy: Double? = nil,
        isMocked: Bool? = nil,
        speed: Double? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.timestampMillis = timestampMillis
        self.accuracy = accuracy
        self.isMocked = isMocked
        self.speed = speed
    }

    /// When the fix was taken.
    public var timestamp: Date { Date(timeIntervalSince1970: Double(timestampMillis) / 1000) }

    /// The sample's position.
    public var coordinate: GeoCoordinate { GeoCoordinate(latitude: latitude, longitude: longitude) }

    /// JSON form, the same as the Flutter package's `LocationSample.toJson()`.
    public func jsonObject() -> [String: Any] {
        var json: [String: Any] = [
            "lat": latitude, "lng": longitude, "timestamp": ISO8601.format(millis: timestampMillis),
        ]
        if let accuracy { json["accuracy"] = accuracy }
        if let isMocked { json["isMocked"] = isMocked }
        if let speed { json["speed"] = speed }
        return json
    }
}

#if canImport(CoreLocation)
    extension LocationSample {
        /// Builds a sample from a `CLLocation`. Speed is used only when it was
        /// measured, and `isMocked` comes from `sourceInformation` on iOS 15+.
        public init(location: CLLocation) {
            var mocked: Bool?
            if #available(iOS 15.0, macOS 12.0, *), let source = location.sourceInformation {
                // isProducedByAccessory (external GPS, CarPlay) is not spoofing.
                mocked = source.isSimulatedBySoftware
            }
            let speedMeasured = location.speed >= 0 && location.speedAccuracy > 0
            self.init(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                timestamp: location.timestamp,
                accuracy: location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil,
                isMocked: mocked,
                speed: speedMeasured ? location.speed : nil)
        }
    }
#endif

/// UTC timestamps in the same form as Dart's `toIso8601String()`.
enum ISO8601 {
    static func format(millis: Int64) -> String {
        var seconds = time_t(millis >= 0 ? millis / 1000 : (millis - 999) / 1000)
        let ms = Int(millis - Int64(seconds) * 1000)
        var parts = tm()
        gmtime_r(&seconds, &parts)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            Int(parts.tm_year) + 1900, Int(parts.tm_mon) + 1, Int(parts.tm_mday),
            Int(parts.tm_hour), Int(parts.tm_min), Int(parts.tm_sec), ms)
    }
}

/// Formats like Dart's `toStringAsFixed`: the exact binary value, rounded
/// half away from zero, so messages are identical on every platform.
func fixed(_ value: Double, _ digits: Int) -> String {
    if !value.isFinite { return "\(value)" }
    // %.80f prints the exact decimal expansion for the magnitudes used here.
    let exact = String(format: "%.80f", abs(value))
    let dot = exact.firstIndex(of: ".")!
    var integer = Array(exact[..<dot])
    let fraction = Array(exact[exact.index(after: dot)...])
    var kept = Array(fraction.prefix(digits))
    if fraction.count > digits, fraction[digits] >= "5" {
        // Add one unit in the last kept place, carrying left.
        var i = kept.count - 1
        var carry = true
        while carry, i >= 0 {
            if kept[i] == "9" { kept[i] = "0"; i -= 1 } else { kept[i] = Character(String(kept[i].wholeNumberValue! + 1)); carry = false }
        }
        i = integer.count - 1
        while carry, i >= 0 {
            if integer[i] == "9" { integer[i] = "0"; i -= 1 } else { integer[i] = Character(String(integer[i].wholeNumberValue! + 1)); carry = false }
        }
        if carry { integer.insert("1", at: 0) }
    }
    let sign = value < 0 ? "-" : ""
    return digits == 0 ? sign + String(integer) : sign + String(integer) + "." + String(kept)
}
