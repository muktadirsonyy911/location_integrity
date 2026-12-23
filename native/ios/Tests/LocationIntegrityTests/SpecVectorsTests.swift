import Foundation
import XCTest

@testable import LocationIntegrity

/// Runs spec/test-vectors.json, generated from the Dart reference
/// implementation. Swift must produce exactly the same findings, messages,
/// scores and geofence results.
final class SpecVectorsTests: XCTestCase {
    private static let vectors: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("../../spec/test-vectors.json").standardizedFileURL
        let data = try! Data(contentsOf: url)
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }()

    private func millis(_ iso: String) -> Int64 {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return Int64((f.date(from: iso)!.timeIntervalSince1970 * 1000).rounded())
    }

    private func double(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    private func sample(_ j: [String: Any]) -> LocationSample {
        LocationSample(
            latitude: double(j["lat"])!, longitude: double(j["lng"])!,
            timestampMillis: millis(j["timestamp"] as! String),
            accuracy: double(j["accuracy"]), isMocked: j["isMocked"] as? Bool, speed: double(j["speed"]))
    }

    private func config(_ j: [String: Any]) -> IntegrityConfig {
        var c = IntegrityConfig()
        for (key, value) in j {
            let n = value as? NSNumber
            switch key {
            case "weights":
                for (s, w) in value as! [String: Any] {
                    c.weights[IntegritySignal(rawValue: s)!] = (w as! NSNumber).intValue
                }
            case "maxSpeedKmh": c.maxSpeedKmh = n!.doubleValue
            case "minImpossibleTravelMeters": c.minImpossibleTravelMeters = n!.doubleValue
            case "repeatedCoordinateCount": c.repeatedCoordinateCount = n!.intValue
            case "historySize": c.historySize = n!.intValue
            case "mediumRiskThreshold": c.mediumRiskThreshold = n!.intValue
            case "highRiskThreshold": c.highRiskThreshold = n!.intValue
            case "syntheticWindow": c.syntheticWindow = n!.intValue
            case "maxSampleAgeSeconds": c.maxSampleAgeMillis = n!.int64Value * 1000
            case "maxClockSkewSeconds": c.maxClockSkewMillis = n!.int64Value * 1000
            default: XCTFail("Unknown config key in vectors: \(key)")
            }
        }
        return c
    }

    private func coordinate(_ j: Any?) -> GeoCoordinate {
        let m = j as! [String: Any]
        return GeoCoordinate(latitude: double(m["lat"])!, longitude: double(m["lng"])!)
    }

    private func geofence(_ j: [String: Any]) -> Geofence {
        if j["type"] as? String == "circle" {
            return CircularGeofence(center: coordinate(j["center"]), radiusMeters: double(j["radiusMeters"])!)
        }
        return PolygonGeofence(vertices: (j["vertices"] as! [Any]).map(coordinate))
    }

    private func describe(_ findings: [IntegrityFinding]) -> [String] {
        findings.map { "\($0.signal.rawValue)|\($0.weight)|\($0.message)" }
    }

    private func expected(_ list: Any?) -> [String] {
        (list as! [[String: Any]]).map {
            "\($0["signal"] as! String)|\(($0["weight"] as! NSNumber).intValue)|\($0["message"] as! String)"
        }
    }

    func testDefaultWeightsMatch() {
        let weights = (Self.vectors["defaults"] as! [String: Any])["weights"] as! [String: Any]
        XCTAssertEqual(weights.count, IntegritySignal.allCases.count)
        for signal in IntegritySignal.allCases {
            XCTAssertEqual((weights[signal.rawValue] as? NSNumber)?.intValue, signal.defaultWeight, signal.rawValue)
        }
    }

    func testAnalyzerMatchesReference() {
        var problems: [String] = []
        for case_ in Self.vectors["analyzer"] as! [[String: Any]] {
            let name = case_["name"] as! String
            let cfg = config(case_["config"] as! [String: Any])
            let analyzer = LocationAnalyzer(config: cfg)
            for (index, step) in (case_["steps"] as! [[String: Any]]).enumerated() {
                let where_ = "\(name) / step \(index + 1)"
                let s = sample(step["sample"] as! [String: Any])
                let found = analyzer.analyze(s, nowMillis: millis(step["now"] as! String))
                let expect = step["expect"] as! [String: Any]

                var inside: Bool?
                if let g = step["geofence"] as? [String: Any] {
                    inside = geofence(g).contains(
                        s.coordinate, toleranceMeters: min(s.accuracy ?? 0, cfg.maxGeofenceToleranceMeters))
                }
                let report = IntegrityReport(findings: found, config: cfg, insideGeofence: inside)

                func check<T: Equatable>(_ what: String, _ exp: T, _ act: T) {
                    if exp != act { problems.append("\(where_): \(what)\n  expected: \(exp)\n  actual:   \(act)") }
                }
                check("findings", expected(expect["findings"]), describe(found))
                check("riskScore", (expect["riskScore"] as! NSNumber).intValue, report.riskScore)
                check("riskLevel", expect["riskLevel"] as! String, report.riskLevel.rawValue)
                check("summary", expect["summary"] as! String, report.summary)
                check("insideGeofence", expect["insideGeofence"] as? Bool, inside)
            }
        }
        XCTAssertTrue(problems.isEmpty, "\(problems.count) mismatches:\n" + problems.joined(separator: "\n"))
    }

    func testDeviceFindingsMatchReference() {
        let cases = (Self.vectors["device"] as! [String: Any])["cases"] as! [[String: Any]]
        for case_ in cases {
            let d = case_["device"] as! [String: Any]
            let device = DeviceIntegrity(
                isRooted: d["isRooted"] as! Bool, isEmulator: d["isEmulator"] as! Bool,
                isDeveloperMode: d["isDeveloperMode"] as! Bool, isDebuggerAttached: d["isDebuggerAttached"] as! Bool,
                isHooked: d["isHooked"] as! Bool, spoofingApps: d["spoofingApps"] as! [String],
                activeMockApps: d["activeMockApps"] as! [String], isAutoTimeDisabled: d["isAutoTimeDisabled"] as! Bool,
                details: d["details"] as! [String], available: d["available"] as! Bool)
            XCTAssertEqual(
                describe(device.findings(config: IntegrityConfig())), expected(case_["expect"]),
                case_["name"] as! String)
        }
    }

    func testGeoMathMatchesReference() {
        let geo = Self.vectors["geoMath"] as! [String: Any]
        let tolerance = double(geo["tolerance"])!
        for c in geo["cases"] as! [[String: Any]] {
            let a = coordinate(c["a"])
            let b = coordinate(c["b"])
            XCTAssertEqual(GeoMath.haversineMeters(a, b), double(c["distanceMeters"])!, accuracy: tolerance)
            XCTAssertEqual(GeoMath.bearingDegrees(a, b), double(c["bearingDegrees"])!, accuracy: tolerance)
        }
    }

    func testFixedMatchesDartRounding() {
        XCTAssertEqual(fixed(0, 1), "0.0")
        XCTAssertEqual(fixed(2.5, 0), "3")
        XCTAssertEqual(fixed(0.125, 2), "0.13")
        XCTAssertEqual(fixed(1.005, 2), "1.00")  // 1.005 is 1.00499999... in binary
        XCTAssertEqual(fixed(9.96, 1), "10.0")
        XCTAssertEqual(fixed(999.5, 0), "1000")
        XCTAssertEqual(fixed(80.06400000000001, 1), "80.1")
    }

    func testIsoFormatMatchesDart() {
        XCTAssertEqual(ISO8601.format(millis: 1_767_258_000_000), "2026-01-01T09:00:00.000Z")
        XCTAssertEqual(ISO8601.format(millis: 1_767_258_000_123), "2026-01-01T09:00:00.123Z")
    }
}
