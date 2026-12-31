// Keep first-frame recovery bounded. A silent reconnect loop would leave the
// operator staring at a black surface with no actionable error.
export function firstFrameRecovery(attempt, maxAttempts = 1) {
  const current = Number.isFinite(Number(attempt)) ? Math.max(0, Math.trunc(Number(attempt))) : 0;
  const limit = Number.isFinite(Number(maxAttempts)) ? Math.max(0, Math.trunc(Number(maxAttempts))) : 1;
  return current < limit ? 'retry' : 'fail';
}
