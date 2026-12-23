# location_integrity verifier (Docker)

An HTTP service that verifies check-ins from the [`location_integrity`](https://pub.dev/packages/location_integrity) Flutter package. Use it when your backend is written in **Node.js, PHP, Python, Java, Go** or anything else that is not Dart: your backend makes one HTTP call and gets back **accept**, **review** or **reject**.

It runs [`location_integrity_server`](https://pub.dev/packages/location_integrity_server) inside a small container:

- Play Integrity (Android) and App Attest (iOS) verification, with the token bound to the exact report
- single-use challenges, so a check-in cannot be replayed
- server-side checks: impossible travel since the user's last check-in, stale or future fixes
- App Attest keys and check-in history kept on a volume, so they survive restarts

```
Flutter app ──► your backend (Node, PHP, ...) ──► verifier (this container)
                 authenticates the user            verifies, decides
```

The app never talks to the verifier directly. Keep the verifier on a private network and protect it with an API key.

## Run it

A ready-made image for amd64 and arm64 is published on GitHub Container Registry:

```sh
docker run -d --name verifier -p 127.0.0.1:8080:8080 \
  -v verifier-data:/data \
  -e VERIFIER_API_KEY="$(openssl rand -hex 32)" \
  ghcr.io/muktadirsonyy911/location-integrity-verifier:latest

curl http://localhost:8080/health
# {"status":"ok","android":false,"ios":false}
```

In production, pin a version such as `:0.1.0` instead of `:latest`. Each image carries a signed build provenance, so you can check it was built from this repository:

```sh
gh attestation verify oci://ghcr.io/muktadirsonyy911/location-integrity-verifier:0.1.0 \
  --owner muktadirsonyy911
```

To build it yourself instead: `docker build -t location-integrity-verifier services/verifier`.

With no platform configured, every check-in is treated as unattested (sent for review by default). Add Android and iOS below. For Docker Compose, copy [`docker-compose.example.yml`](docker-compose.example.yml) and [`.env.example`](.env.example).

## Configuration

All settings are environment variables.

| Variable | Required | Meaning |
|---|---|---|
| `VERIFIER_API_KEY` | yes | Secret your backend sends as `Authorization: Bearer <key>`. At least 32 characters: `openssl rand -hex 32`. Use `VERIFIER_API_KEYS=new,old` to rotate without downtime. |
| `ANDROID_PACKAGE_NAME` | Android | Your application id, for example `com.example.app` |
| `GOOGLE_APPLICATION_CREDENTIALS` | Android | Path to a Google Cloud service account key (JSON) that can call the Play Integrity API. Mount it read-only. Or pass the JSON itself in `GOOGLE_SERVICE_ACCOUNT_JSON`. |
| `PLAY_CERTIFICATE_SHA256` | recommended | Your app signing certificate SHA-256 from Play Console, comma-separated |
| `APPLE_TEAM_ID` | iOS | Your 10-character Apple team id |
| `APPLE_BUNDLE_ID` | iOS | Your iOS bundle id |
| `APP_ATTEST_DEVELOPMENT` | no | `true` to accept keys from development builds. Keep `false` in production. |
| `DECISION_LOW_RISK` / `_MEDIUM_RISK` / `_HIGH_RISK` | no | `accept`, `review` or `reject`. Defaults: accept, review, reject. |
| `DECISION_UNATTESTED` | no | For devices that could not attest. Default `review`. |
| `DECISION_SERVER_FINDING` | no | When the server's own checks find a problem. Default `review`. |
| `DECISION_OUTSIDE_GEOFENCE` | no | `ignore` (default), `accept`, `review` or `reject` |
| `MAX_SPEED_KMH` | no | Travel faster than this between two check-ins is flagged. Default `300`. |
| `MAX_SAMPLE_AGE_SECONDS` | no | Older fixes are flagged. Default `600`. |
| `PORT`, `DATA_DIR` | no | Default `8080` and `/data` |

Apple's App Attestation Root CA is included in the image, downloaded from [apple.com](https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem) (SHA-256 `1C:B9:82:3B:A2:8B:A6:AD:2D:33:A0:06:94:1D:E2:AE:4F:51:3E:F1:D4:E8:31:B9:F7:E0:FA:7B:62:42:C9:32`).

The service refuses to start with a clear message when a setting is missing or half-configured.

## API

Every endpoint except `/health` needs `Authorization: Bearer <VERIFIER_API_KEY>`. Bodies are JSON. `subject` is **your user id**, from your own authentication: challenges, App Attest keys and history are tied to it, so one user cannot use another's.

| Endpoint | Body | Response |
|---|---|---|
| `GET /health` | | `{"status":"ok","android":true,"ios":true}` |
| `POST /v1/challenge` | `{"subject":"user-42"}` | `{"challenge":"..."}`, single use, valid 5 minutes |
| `POST /v1/register` | `{"subject":"user-42","registration":{...}}` | `{"accepted":true}` or `{"accepted":false,"problem":"..."}` |
| `POST /v1/check-in` | `{"subject":"user-42","checkIn":{...}}` | the result below |

Check-in result:

```json
{
  "decision": "accept",
  "attested": true,
  "platform": "playIntegrity",
  "problems": [],
  "serverFindings": [],
  "riskScore": 0,
  "riskLevel": "low",
  "sample": {"lat": 23.8103, "lng": 90.4125, "timestamp": "2026-12-23T09:00:00.000Z", "accuracy": 8.0},
  "insideGeofence": true,
  "report": { "...": "the full report, for your audit log" }
}
```

Store `report` with the check-in. Use `sample` as the check-in location: it is the location that was attested. **Do not send `problems` to the app**: detailed reasons help someone tune their spoofing. Show a neutral message such as "We could not verify your location".

Status codes: `400` bad request, `401` wrong key, `503` Google's API is unreachable (temporary: ask the app to retry, do not treat it as fraud).

## Your backend: three routes

Your app talks to your backend, which adds the user id and forwards to the verifier. In Flutter:

```dart
final integrity = LocationIntegrity(
  attestation: AttestationOptions(
    cloudProjectNumber: 123456789012,                       // Android
    getChallenge: () => api.getChallenge(),                 // your GET /challenge
    registerDevice: (body) => api.registerDevice(body),     // your POST /register
  ),
);

final checkIn = await integrity.checkIn(
  LocationSample.fromGeolocator(position.toJson()),
);
await api.submitCheckIn(checkIn.toJson());                  // your POST /checkin
```

`registerDevice` should throw when your backend answers with an error, so return a non-2xx status when the verifier says `accepted: false`.

### Node.js (Express)

```js
const VERIFIER = process.env.VERIFIER_URL; // e.g. http://verifier:8080
const KEY = process.env.VERIFIER_API_KEY;

async function verifier(path, body) {
  const res = await fetch(`${VERIFIER}${path}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${KEY}` },
    body: JSON.stringify(body),
  });
  if (!res.ok) throw Object.assign(new Error(`verifier ${res.status}`), { status: res.status });
  return res.json();
}

// req.user comes from your own authentication middleware.
app.get('/challenge', async (req, res) => {
  const { challenge } = await verifier('/v1/challenge', { subject: req.user.id });
  res.json({ challenge });
});

app.post('/register', async (req, res) => {
  const r = await verifier('/v1/register', { subject: req.user.id, registration: req.body });
  res.status(r.accepted ? 200 : 400).json({ accepted: r.accepted });
});

app.post('/checkin', async (req, res) => {
  try {
    const r = await verifier('/v1/check-in', { subject: req.user.id, checkIn: req.body });
    await db.checkIns.insert({ userId: req.user.id, decision: r.decision, location: r.sample, report: r.report, problems: r.problems });
    res.json({ decision: r.decision });
  } catch (e) {
    res.status(e.status === 503 ? 503 : 500).json({ error: 'try again' });
  }
});
```

### PHP (Laravel)

```php
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Http;

function verifier(string $path, array $body): array {
    return Http::withToken(env('VERIFIER_API_KEY'))
        ->timeout(15)
        ->post(env('VERIFIER_URL') . $path, $body)
        ->throw()
        ->json();
}

Route::middleware('auth:sanctum')->group(function () {
    Route::get('/challenge', fn (Request $r) =>
        ['challenge' => verifier('/v1/challenge', ['subject' => (string) $r->user()->id])['challenge']]);

    Route::post('/register', function (Request $r) {
        $res = verifier('/v1/register', ['subject' => (string) $r->user()->id, 'registration' => $r->json()->all()]);
        return response(['accepted' => $res['accepted']], $res['accepted'] ? 200 : 400);
    });

    Route::post('/checkin', function (Request $r) {
        $res = verifier('/v1/check-in', ['subject' => (string) $r->user()->id, 'checkIn' => $r->json()->all()]);
        CheckIn::create([
            'user_id' => $r->user()->id,
            'decision' => $res['decision'],
            'lat' => $res['sample']['lat'] ?? null,
            'lng' => $res['sample']['lng'] ?? null,
            'report' => json_encode($res['report'] ?? null),
        ]);
        return ['decision' => $res['decision']];
    });
});
```

### Python (FastAPI)

```python
import os, httpx
from fastapi import Depends, FastAPI, HTTPException, Request

app = FastAPI()
client = httpx.AsyncClient(
    base_url=os.environ["VERIFIER_URL"],
    headers={"authorization": f"Bearer {os.environ['VERIFIER_API_KEY']}"},
    timeout=15,
)

async def verifier(path: str, body: dict) -> dict:
    res = await client.post(path, json=body)
    if res.status_code == 503:
        raise HTTPException(503, "try again")
    res.raise_for_status()
    return res.json()

@app.get("/challenge")
async def challenge(user=Depends(current_user)):  # your own auth
    return {"challenge": (await verifier("/v1/challenge", {"subject": str(user.id)}))["challenge"]}

@app.post("/register")
async def register(request: Request, user=Depends(current_user)):
    res = await verifier("/v1/register", {"subject": str(user.id), "registration": await request.json()})
    if not res["accepted"]:
        raise HTTPException(400, "registration refused")
    return {"accepted": True}

@app.post("/checkin")
async def check_in(request: Request, user=Depends(current_user)):
    res = await verifier("/v1/check-in", {"subject": str(user.id), "checkIn": await request.json()})
    save_check_in(user.id, res["decision"], res.get("sample"), res.get("report"))
    return {"decision": res["decision"]}
```

## Operations

- **One instance.** Challenges are kept in memory and keys and history in files on `/data`, so run a single container with a persistent volume. For several instances, write a Dart service on [`location_integrity_server`](https://pub.dev/packages/location_integrity_server) with database-backed stores.
- **Restarts** lose only outstanding challenges (valid for 5 minutes anyway); apps fetch a new one.
- **Logs** show method, path, status and time. Request bodies, which hold user locations, are never logged.
- **Health:** `GET /health`, and the image's own `HEALTHCHECK`.
- **Security:** do not expose the port to the internet. The container runs as a non-root user on a `scratch` image with no shell.

## Development

```sh
cd services/verifier
dart pub get        # uses the server package from this repo (pubspec_overrides.yaml)
dart test
dart run bin/server.dart
```

The Docker image builds against the published `location_integrity_server` from pub.dev.

To release a new image: `git tag verifier-v0.1.1 && git push origin verifier-v0.1.1`. The [Verifier image](../../.github/workflows/verifier-image.yml) workflow tests the image, then publishes `:0.1.1`, `:0.1` and `:latest`.
