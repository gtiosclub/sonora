//
//  token.js
//  Sonora
//
//  Created by Shreeya Garg on 11/28/26.
//

const { RtcTokenBuilder, RtcRole } = require("agora-token");

module.exports = (req, res) => {
  const channel = req.query.channel;
  const uid = Number(req.query.uid || 0);

  if (!channel) {
    return res.status(400).json({ error: "channel is required" });
  }

  const appId = process.env.AGORA_APP_ID;
  const appCertificate = process.env.AGORA_APP_CERTIFICATE;
  const expireSeconds = 3600; // 1 hour
  const now = Math.floor(Date.now() / 1000);

  const token = RtcTokenBuilder.buildTokenWithUid(
    appId,
    appCertificate,
    channel,
    uid,
    RtcRole.PUBLISHER,
    now + expireSeconds,
    now + expireSeconds
  );

  res.status(200).json({ token, appId, uid, channel });
};
