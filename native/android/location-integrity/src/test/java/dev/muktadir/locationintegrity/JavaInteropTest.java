package dev.muktadir.locationintegrity;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import java.util.Arrays;
import java.util.List;
import org.junit.Test;

/** The public API is usable from Java without Kotlin-specific tricks. */
public class JavaInteropTest {
    private static final long T0 = 1_767_258_000_000L;

    @Test
    public void configBuilderAndAnalyzer() throws Exception {
        IntegrityConfig config = IntegrityConfig.builder()
                .maxSpeedKmh(200)
                .weight(IntegritySignal.mockLocation, 80)
                .build();
        assertEquals(200.0, config.getMaxSpeedKmh(), 0);
        assertEquals(80, config.weightOf(IntegritySignal.mockLocation));

        LocationAnalyzer analyzer = new LocationAnalyzer(config);
        LocationSample mocked = new LocationSample(23.8103, 90.4125, T0, 0.5, true, null);
        List<IntegrityFinding> findings = analyzer.analyze(mocked, T0);
        IntegrityReport report = IntegrityReport.fromFindings(findings, config);

        assertEquals(100, report.getRiskScore());
        assertEquals(RiskLevel.high, report.getRiskLevel());
        assertFalse(report.isTrusted());
        assertTrue(report.has(IntegritySignal.mockLocation));
        assertEquals(1, report.toJson().getInt("schemaVersion"));
    }

    @Test
    public void shortConstructorsAndGeofences() {
        LocationSample sample = new LocationSample(23.8103, 90.4125, T0);
        assertEquals(null, sample.getAccuracy());

        Geofence office = new CircularGeofence(new GeoCoordinate(23.8103, 90.4125), 100);
        assertTrue(office.contains(sample.getCoordinate()));

        Geofence outlet = new PolygonGeofence(Arrays.asList(
                new GeoCoordinate(23.81, 90.41),
                new GeoCoordinate(23.82, 90.41),
                new GeoCoordinate(23.82, 90.42)));
        assertFalse(outlet.contains(new GeoCoordinate(0, 0), 25));

        assertEquals(0.0, GeoMath.haversineMeters(sample.getCoordinate(), sample.getCoordinate()), 0);
        assertTrue(DeviceIntegrity.UNAVAILABLE.toFindings(new IntegrityConfig()).isEmpty());
        assertEquals(11, IntegrityConfigKt.getDefaultSpoofingPackages().size());
    }
}
