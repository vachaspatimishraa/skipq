import 'dotenv/config';
import { hashPassword, encryptSecret } from '../src/crypto.js';

async function main() {
  // This seed template demonstrates exact multi-tenant seeding when PostgreSQL is connected.
  // Note: Install @prisma/client after running `npx prisma generate` against your PostgreSQL DB.
  const dmPw = await hashPassword('dm123');
  const tempPw = await hashPassword('temp123');
  const vmPw = await hashPassword('vm123');
  const encKey = encryptSecret('demo-store-api-key');

  console.log('[seed] Ready to seed PostgreSQL with Argon2id hashes & AES-256-GCM encrypted keys:', {
    stores: ['DM (Downtown Metro)', 'VM (Vishal Mega Mart)'],
    guards: ['DM-G01', 'DM-G02 (mustReset)', 'VM-G01'],
    hashSample: dmPw.slice(0, 22) + '...',
    tempHashLen: tempPw.length,
    vmHashLen: vmPw.length,
    encryptedKeyPrefix: encKey.slice(0, 20) + '...'
  });
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
