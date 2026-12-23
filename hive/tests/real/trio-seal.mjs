// GitHub 的文件只放公开信息。邀请和临时入网钥匙先用接收方的公钥加密。
import { createCipheriv, createDecipheriv, generateKeyPairSync, privateDecrypt, publicEncrypt, randomBytes } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';

const [, , action, keyFile, input, output] = process.argv;
const encoding = {
  publicKeyEncoding: { type: 'spki', format: 'pem' },
  privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
};

if (action === 'key') {
  const { publicKey, privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048, ...encoding });
  writeFileSync(keyFile, privateKey, { mode: 0o600 });
  writeFileSync(input, publicKey);
} else if (action === 'seal') {
  const key = randomBytes(32);
  const nonce = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, nonce);
  const data = Buffer.concat([cipher.update(readFileSync(input)), cipher.final()]);
  const wrapped = publicEncrypt({ key: readFileSync(keyFile), oaepHash: 'sha256' }, key);
  writeFileSync(output, JSON.stringify([wrapped, nonce, cipher.getAuthTag(), data].map(part => part.toString('base64'))));
} else if (action === 'open') {
  const [wrapped, nonce, tag, data] = JSON.parse(readFileSync(input, 'utf8')).map(part => Buffer.from(part, 'base64'));
  const key = privateDecrypt({ key: readFileSync(keyFile), oaepHash: 'sha256' }, wrapped);
  const cipher = createDecipheriv('aes-256-gcm', key, nonce);
  cipher.setAuthTag(tag);
  writeFileSync(output, Buffer.concat([cipher.update(data), cipher.final()]), { mode: 0o600 });
} else {
  throw new Error('未知操作');
}
