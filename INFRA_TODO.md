# INFRA TODO: AI debate opponent

Steps only a person with the accounts can do, in order.

## 1. Host the key server on Vercel (`Sonora/sonora-ai-server`)
The AI debate needs a short-lived OpenAI key. This server hands one out only to
signed-in Sonora users, so the real OpenAI key never ships inside the app.

1. Log in with the club's Vercel account: `cd Sonora/sonora-ai-server && npx vercel login`
2. Deploy: `npx vercel deploy --prod`
3. Add the OpenAI key: `npx vercel env add OPENAI_API_KEY production`, paste the key, then redeploy with `npx vercel deploy --prod`
4. Copy the production URL. In `Sonora/Sonora/LiveSession/Model/RealtimeKeyService.swift`, set
   `serverURL` to `URL(string: "https://<your-project>.vercel.app/api/realtime-key")`
5. Optional check: `curl -X POST https://<your-project>.vercel.app/api/realtime-key` should return `401 Sign in first`

Until step 4 is done, the app falls back to `OPENAI_API_KEY` in your local, gitignored
`Secrets.plist`. That's fine for development but must not ship.

## 2. Rotate exposed keys
- **OpenAI:** the key was shared in chat while this was being built. Create a new key at platform.openai.com, put it in Vercel (step 1.3), and revoke the old one.
- **Deepgram:** a key was committed in `Secrets.plist` and deleted later (commit 9c1069c), but it's still readable in git history. Create a new key in Deepgram and revoke the old one.

## 3. Tuxley art from Figma
Export the penguin from the "AI Live Session Open Mouth" and "AI Live Session Closed Mouth"
frames as PNGs (@2x and @3x). Add them to `Shared/Assets.xcassets` named **TuxleyMicOpen** and
**TuxleyMicClosed**. The screen picks them up automatically. Until then it uses the existing Tuxley poses.

## 4. Test on a real iPhone
The simulator on the build machine has no camera or mic, so on a phone, check that:
- the AI's voice comes out of the speaker while your mic stays live
- your recording uploads and the analysis runs after **End session**
