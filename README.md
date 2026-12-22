# athletiq

Athletic Performance Improvement Platform

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Fitness assessment backend (local development)

Start the FastAPI backend from the `backend` directory. On Windows, create the
virtual environment once, install the declared dependencies, and run Uvicorn:

```powershell
cd backend
py -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

Confirm it is reachable at `http://127.0.0.1:8000/health`. For web development
on the same computer, the API defaults to that address. For a physical Android
phone, the API defaults to `http://192.168.1.33:8000` and can be overridden with
`--dart-define=PHYSICAL_ANDROID_API_URL=http://<computer-LAN-IP>:8000`. Keep the
phone and computer on the same Wi-Fi and allow Python through the development
machine's firewall. The debug/profile Android manifests include INTERNET
permission; the debug manifest allows local HTTP. For an Android emulator, set
`--dart-define=ANDROID_EMULATOR=true` (or explicitly set
`--dart-define=API_BASE_URL=http://10.0.2.2:8000`). Never use `10.0.2.2` on a
physical phone. FastAPI must bind to `0.0.0.0:8000` for LAN access. Use HTTPS
for deployed or production backends. iOS devices also require a reachable
backend address and transport configuration permitted by Apple's App Transport
Security.

The Fitness Assessment camera prefers the Android front-facing camera and shows
a switch-camera control when another camera is available. The preview is a
live camera feed; positioning checks upload a captured frame to the existing
`/api/fitness-assessment/verify-frame` endpoint.

The backend uses MediaPipe Tasks on installations that do not expose the legacy
`mp.solutions` API. The official Lite Pose Landmarker model is stored at
`backend/models/pose_landmarker_lite.task`; by default the backend resolves this
path relative to the backend project, independent of the current working
directory. `MEDIAPIPE_POSE_MODEL_PATH` in `backend/.env` or the process
environment can override it with an absolute path or a path relative to
`backend/`. A missing, empty, or invalid model produces an explicit positioning
failure instead of fake landmarks. The IMAGE-mode positioning detector is
cached and released when FastAPI shuts down. The Vertical Jump camera workflow
records a continuous clip and calculates flight-time height only when both feet
are visible in every analyzed frame, timestamps are continuous, and
takeoff/landing posture checks pass. Missing models or invalid clips produce an
error, not an AI score. Test the algorithm with
`cd backend; .\.venv\Scripts\python.exe -m pytest`.

The other five tests are not yet camera-automated: their current results remain
supervised/manual. One-repetition maximum uses actual entered load and reps;
camera pose does not infer weight. A supervised manual fallback is separately
labelled for Vertical Jump when AI positioning is unavailable. No real-camera
footage is included in the repository, so the video analyzer must still be
validated with representative recordings on a configured device and backend.
