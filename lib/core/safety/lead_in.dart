/// The exact-zero lead-in before every start (safety-engine.md §4): shared
/// by the file player, live mode and the generator.
library;

/// Exact zero before any song, and after a seek or resume.
const double startSilence = 0.5;

/// Longest lead-in the user can choose (Output → Silence before playing,
/// 2026-10-18: some Bluetooth receivers clip the first notes while they
/// wake up). Longer exact-zero silence is only safer; [startSilence] stays
/// the minimum.
const double maxLeadIn = 2.0;

/// [leadIn] clamped to [startSilence]…[maxLeadIn].
double clampLeadIn(double leadIn) => leadIn < startSilence
    ? startSilence
    : (leadIn > maxLeadIn ? maxLeadIn : leadIn);
