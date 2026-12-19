# Pinpoint 0.2

Pinpoint is a menu bar app for Apple silicon Macs running macOS 14 or later. It draws an orange ring over a target on the primary display. Pinpoint processes camera frames locally and needs no account or server.

## Build from source

Open `Pinpoint.xcodeproj` in Xcode, select **My Mac**, and press **⌘R**. Look for **Pinpoint** in the menu bar. The app has no Dock icon or main window. Once built, it runs without Xcode.

## Mark successive targets

1. Open **Pinpoint** in the menu bar. The default is **Index finger**. Choose **Aim with** to change it before starting.
2. Choose **Start Pointing** and allow camera access if asked. Keep one hand visible with your wrist in view and your thumb and index finger apart.
3. Aim the blue dot. When the menu bar says **Pinch to mark**, touch your index finger to your thumb. An orange ring stays at the last open-hand position.
4. Say something like *“Describe the button inside the orange ring.”* Use Skydive’s own voice or text input.
5. Spread your fingers again, aim and pinch. The new ring immediately replaces the old one. Each ring clears automatically after eight seconds. A held pinch cannot repeat. To give an agent longer, release and pinch the same spot again.
6. Choose **Stop Pointing** at the top of the active menu to end capture and remove both overlays. **Clear Mark** only removes the ring. **Quit Pinpoint** ends the app.

**The camera stays on between marks**, including when you lower your hand or the ring expires. The eight seconds are a local display timer. Pinpoint receives no completion signal from Skydive. A mark stays at a screen coordinate, so scrolling or moving windows can change what it indicates.

## Aim with

| Mode | How to use it |
| --- | --- |
| Index finger | Move your fingertip. Keep the thumb spread until you want to mark. |
| Eyes (experimental) | Hold your head still and look at the five numbered targets as they appear. Both pupils need to be visible. Look toward a region to move the blue dot, then confirm with a hand pinch. |
| Shoulders | Start centered with both shoulders visible. Move your upper body sideways or up and down. Pinch to confirm. |

All three modes use the default Mac video camera. Pinpoint requests 720p for eye aiming when available. Use a front-facing view with even lighting, close enough to see both eyes and far enough back to see your hand. The webcam estimate works best for broad regions. Glare, blinking, small face images and head motion can affect it. If calibration is too noisy, lacks enough movement or gets insufficient samples in 30 seconds, the session stops. Select **Index finger** or retry. Stop and start to recalibrate after changing posture.

The app estimates gaze from pupil locations relative to the eye corners using Apple Vision. It does not rely on an infrared tracker, TrueDepth or a system-wide eye tracking setting. Dedicated tracker hardware and eye-only clicking are unsupported. Body input uses shoulder position only. There is no camera selector or multiple-display targeting.

## How the inputs reach an app

- **Local camera** runs hand tracking and adds only the selected face or body request. Images stay in memory on the Mac. Pinpoint has no network, microphone, screen capture or recording code.
- **Physical input layer** converts the measurements to a normalized aim point and a deliberate open-to-pinch gesture. Calibration is discarded on stop. Consecutive open and closed readings are required, and lost tracking disarms the pinch.
- **Outputs** receive independent preview and confirmed target events. The included output is a pair of click-through macOS panels. Skydive and other screen-aware assistants can use the ring if their screen capture includes it. The confirmed marker also has a macOS accessibility label, `Pinpoint target`, and screen position. The app does not inject mouse events or send prompts. No dedicated Skydive, third-party agent or native app command adapter is connected. The overlay can appear in screen shares.

## Local checks

From this project directory with the Swift toolchain installed, run `Tests/run.sh` for gesture, calibration and session checks. `Tests/run.sh --vision` exercises Vision with generated empty frames. `Tests/run.sh --panels` briefly displays native panels. These checks never open a live camera. They do not establish gaze accuracy or an assistant’s response to the marker.

## License

[MIT](LICENSE)
