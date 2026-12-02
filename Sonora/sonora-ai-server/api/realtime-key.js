//
//  realtime-key.js
//  Sonora
//
//  Hands the app a short-lived OpenAI Realtime key for an AI debate, so the real
//  OPENAI_API_KEY stays on the server. Only signed-in Sonora users can get one:
//  the request must carry their Firebase ID token.
//
//  POST /api/realtime-key
//  Authorization: Bearer <Firebase ID token>
//  -> { "value": "ek_...", "expires_at": 1234567890 }
//

const { createRemoteJWKSet, jwtVerify } = require("jose");

const FIREBASE_PROJECT_ID = process.env.FIREBASE_PROJECT_ID || "sonora-fc84d";
const MODEL = "gpt-realtime-mini";

// Google's public keys for Firebase ID tokens (cached by jose between calls).
const firebaseKeys = createRemoteJWKSet(
  new URL("https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com")
);

module.exports = async (req, res) => {
  if (req.method !== "POST") {
    return res.status(405).json({ error: "POST only" });
  }

  const idToken = (req.headers.authorization || "").replace(/^Bearer /, "");
  if (!idToken) {
    return res.status(401).json({ error: "Sign in first" });
  }
  try {
    await jwtVerify(idToken, firebaseKeys, {
      issuer: `https://securetoken.google.com/${FIREBASE_PROJECT_ID}`,
      audience: FIREBASE_PROJECT_ID,
    });
  } catch {
    return res.status(401).json({ error: "Invalid or expired sign-in" });
  }

  const response = await fetch("https://api.openai.com/v1/realtime/client_secrets", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${process.env.OPENAI_API_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ session: { type: "realtime", model: MODEL } }),
  });

  if (!response.ok) {
    console.error("OpenAI client_secrets failed", response.status, await response.text());
    return res.status(502).json({ error: "Couldn't start an AI session" });
  }

  const { value, expires_at } = await response.json();
  res.status(200).json({ value, expires_at });
};
