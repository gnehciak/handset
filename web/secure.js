// ChaCha20-Poly1305 and SHA-256 in plain JS. Browsers switch off WebCrypto on http:// pages, and a page
// served from a Mac on the local network can't have a certificate the phone trusts.
"use strict";
const Secure = (() => {
  const K = new Uint32Array([
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2]);
  const ror = (x, n) => (x >>> n) | (x << (32 - n));
  const rol = (x, n) => (x << n) | (x >>> (32 - n));

  function sha256(msg) {
    const h = new Uint32Array([0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19]);
    const buf = new Uint8Array(((msg.length + 9 + 63) >> 6) << 6);
    buf.set(msg); buf[msg.length] = 0x80;
    const dv = new DataView(buf.buffer), w = new Uint32Array(64);
    dv.setUint32(buf.length - 4, msg.length * 8);
    for (let o = 0; o < buf.length; o += 64) {
      for (let i = 0; i < 16; i++) w[i] = dv.getUint32(o + i * 4);
      for (let i = 16; i < 64; i++) {
        const a = w[i - 15], b = w[i - 2];
        w[i] = w[i - 16] + (ror(a, 7) ^ ror(a, 18) ^ (a >>> 3)) + w[i - 7] + (ror(b, 17) ^ ror(b, 19) ^ (b >>> 10));
      }
      let [a, b, c, d, e, f, g, i8] = h;
      for (let i = 0; i < 64; i++) {
        const t1 = (i8 + (ror(e, 6) ^ ror(e, 11) ^ ror(e, 25)) + ((e & f) ^ (~e & g)) + K[i] + w[i]) | 0;
        const t2 = ((ror(a, 2) ^ ror(a, 13) ^ ror(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))) | 0;
        i8 = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0;
      }
      h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += i8;
    }
    const out = new Uint8Array(32), ov = new DataView(out.buffer);
    h.forEach((v, i) => ov.setUint32(i * 4, v));
    return out;
  }

  function block(key, counter, nonce) {
    const kv = new DataView(key.buffer, key.byteOffset, 32), nv = new DataView(nonce.buffer, nonce.byteOffset, 12);
    const s = new Int32Array(16);
    s[0] = 0x61707865; s[1] = 0x3320646e; s[2] = 0x79622d32; s[3] = 0x6b206574;
    for (let i = 0; i < 8; i++) s[4 + i] = kv.getUint32(i * 4, true);
    s[12] = counter;
    for (let i = 0; i < 3; i++) s[13 + i] = nv.getUint32(i * 4, true);
    const x = s.slice();
    const q = (a, b, c, d) => {
      x[a] += x[b]; x[d] = rol(x[d] ^ x[a], 16); x[c] += x[d]; x[b] = rol(x[b] ^ x[c], 12);
      x[a] += x[b]; x[d] = rol(x[d] ^ x[a], 8);  x[c] += x[d]; x[b] = rol(x[b] ^ x[c], 7);
    };
    for (let i = 0; i < 10; i++) {
      q(0, 4, 8, 12); q(1, 5, 9, 13); q(2, 6, 10, 14); q(3, 7, 11, 15);
      q(0, 5, 10, 15); q(1, 6, 11, 12); q(2, 7, 8, 13); q(3, 4, 9, 14);
    }
    const out = new Uint8Array(64), ov = new DataView(out.buffer);
    for (let i = 0; i < 16; i++) ov.setInt32(i * 4, x[i] + s[i], true);
    return out;
  }

  function xor(key, nonce, data) {
    const out = new Uint8Array(data.length);
    for (let o = 0, n = 1; o < data.length; o += 64, n++) {
      const b = block(key, n, nonce), end = Math.min(64, data.length - o);
      for (let i = 0; i < end; i++) out[o + i] = data[o + i] ^ b[i];
    }
    return out;
  }

  const little = (b) => { let n = 0n; for (let i = b.length - 1; i >= 0; i--) n = (n << 8n) | BigInt(b[i]); return n; };
  const P = (1n << 130n) - 5n;

  function tag(key, nonce, ct) {
    const otk = block(key, 0, nonce);
    const r = little(otk.subarray(0, 16)) & 0x0ffffffc0ffffffc0ffffffc0fffffffn, s = little(otk.subarray(16, 32));
    const padded = (ct.length + 15) & ~15, m = new Uint8Array(padded + 16);
    m.set(ct); new DataView(m.buffer).setUint32(padded + 8, ct.length, true);
    let acc = 0n;
    for (let o = 0; o < m.length; o += 16) acc = ((acc + little(m.subarray(o, o + 16)) + (1n << 128n)) * r) % P;
    acc += s;
    const out = new Uint8Array(16);
    for (let i = 0; i < 16; i++) { out[i] = Number(acc & 255n); acc >>= 8n; }
    return out;
  }

  const nonceFor = (n) => { const b = new Uint8Array(12), v = new DataView(b.buffer); v.setUint32(4, n >>> 0, true); v.setUint32(8, Math.floor(n / 2 ** 32), true); return b; };

  return {
    sha256,
    seal(key, n, data) {
      const nonce = nonceFor(n), ct = xor(key, nonce, data), out = new Uint8Array(ct.length + 16);
      out.set(ct); out.set(tag(key, nonce, ct), ct.length);
      return out;
    },
    open(key, n, box) {
      if (box.length < 16) return null;
      const nonce = nonceFor(n), ct = box.subarray(0, box.length - 16), t = tag(key, nonce, ct);
      let diff = 0;
      for (let i = 0; i < 16; i++) diff |= t[i] ^ box[ct.length + i];
      return diff ? null : xor(key, nonce, ct);
    },
  };
})();
if (typeof module !== "undefined") module.exports = Secure;
