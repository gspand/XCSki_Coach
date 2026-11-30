// Streaming encryption for stored sync files (AES-256-GCM in 1 MiB frames).
//
// File layout: "XCE1" magic, then frames of
//   u32 BE plaintext length | 12 byte IV | 16 byte tag | ciphertext
// and a final frame with length 0 that authenticates the end of the file, so
// a truncated file never decrypts silently. The frame index is bound into the
// additional authenticated data, so frames cannot be reordered or dropped.
import crypto from "node:crypto";
import { Transform } from "node:stream";

const MAGIC = Buffer.from("XCE1");
const FRAME = 1 << 20;

function aad(index, last) {
  const b = Buffer.alloc(9);
  b.writeBigUInt64BE(BigInt(index));
  b[8] = last ? 1 : 0;
  return b;
}

function seal(key, index, plain, last) {
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv("aes-256-gcm", key, iv);
  c.setAAD(aad(index, last));
  const body = Buffer.concat([c.update(plain), c.final()]);
  const head = Buffer.alloc(4);
  head.writeUInt32BE(plain.length);
  return Buffer.concat([head, iv, c.getAuthTag(), body]);
}

export function encryptStream(key) {
  let pending = [];
  let size = 0;
  let index = 0;
  let started = false;
  return new Transform({
    transform(chunk, _enc, done) {
      if (!started) { this.push(MAGIC); started = true; }
      pending.push(chunk);
      size += chunk.length;
      while (size >= FRAME) {
        const all = Buffer.concat(pending);
        this.push(seal(key, index++, all.subarray(0, FRAME), false));
        const rest = all.subarray(FRAME);
        pending = rest.length ? [rest] : [];
        size = rest.length;
      }
      done();
    },
    flush(done) {
      if (!started) this.push(MAGIC);
      if (size) this.push(seal(key, index++, Buffer.concat(pending), false));
      this.push(seal(key, index, Buffer.alloc(0), true));
      done();
    },
  });
}

export function decryptStream(key) {
  let buf = Buffer.alloc(0);
  let index = 0;
  let magic = false;
  let ended = false;
  return new Transform({
    transform(chunk, _enc, done) {
      buf = Buffer.concat([buf, chunk]);
      try {
        if (!magic) {
          if (buf.length < 4) return done();
          if (!buf.subarray(0, 4).equals(MAGIC)) throw new Error("bad_magic");
          buf = buf.subarray(4);
          magic = true;
        }
        while (buf.length >= 32) {
          if (ended) throw new Error("trailing_data");
          const len = buf.readUInt32BE(0);
          if (len > FRAME) throw new Error("bad_frame");
          if (buf.length < 32 + len) break;
          const iv = buf.subarray(4, 16);
          const tag = buf.subarray(16, 32);
          const body = buf.subarray(32, 32 + len);
          const last = len === 0;
          const d = crypto.createDecipheriv("aes-256-gcm", key, iv);
          d.setAAD(aad(index++, last));
          d.setAuthTag(tag);
          const plain = Buffer.concat([d.update(body), d.final()]);
          buf = buf.subarray(32 + len);
          if (last) ended = true; else this.push(plain);
        }
        done();
      } catch (e) { done(e); }
    },
    flush(done) {
      done(ended && buf.length === 0 ? null : new Error("truncated"));
    },
  });
}
