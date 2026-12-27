const c = require("crypto"), S = require("../web/secure.js");
for (let i = 0; i < 400; i++) {
  const key = new Uint8Array(c.randomBytes(32)), data = new Uint8Array(c.randomBytes(i)), n = i * 7919;
  if (!c.createHash("sha256").update(data).digest().equals(Buffer.from(S.sha256(data)))) throw "sha " + i;
  const nonce = Buffer.alloc(12); nonce.writeUInt32LE(n, 4);
  const e = c.createCipheriv("chacha20-poly1305", key, nonce, { authTagLength: 16 });
  const want = Buffer.concat([e.update(data), e.final(), e.getAuthTag()]), got = S.seal(key, n, data);
  if (!want.equals(Buffer.from(got))) throw "seal " + i;
  if (!Buffer.from(S.open(key, n, got)).equals(Buffer.from(data))) throw "open " + i;
  got[0] ^= 1; if (S.open(key, n, got)) throw "tamper " + i;
}
console.log("crypto ok");
