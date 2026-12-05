import { writePrivateSecretFile } from '@myutils/secret-file';

// A durable one-submit receipt, written before an account submission that must
// never repeat (signup, token creation, 2FA enrollment, a recovery view): a
// timeout or restart then cannot submit twice. An existing receipt throws
// `message`; the caller inspects the earlier attempt instead of repeating it.
export async function reserveAttempt(file, message, details = {}) {
  const receipt = await writePrivateSecretFile(file, JSON.stringify({ attemptedAt: new Date().toISOString(), ...details }));
  if (receipt.conflict || !receipt.changed) throw new Error(message);
}
