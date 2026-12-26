#ifndef RUNNER_FRAME_GUARD_H_
#define RUNNER_FRAME_GUARD_H_

// Keeps Flutter from reading past the end of its frame while the window grows
// (frame_guard.cc). Call before the first FlView is made.
void install_frame_guard();

#endif  // RUNNER_FRAME_GUARD_H_
