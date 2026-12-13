# NVIDIA 620 EGL memory leak (regression from 595)

Bug report for NVIDIA, with a standalone reproducer (`egl-leak-test.c`). Found 2026-12-09
while chasing a compositor that grew without bound.

## Summary

With driver **620.73.04**, a vector inside `libnvidia-eglcore.so` grows by about 24 bytes every
time the driver does a submission kickoff for certain EGL/GL calls, and it is never shrunk or
freed while the display stays initialised. A Wayland compositor makes these calls every frame
for every output, so its memory grows forever: about 4 MB/min with video playing on three
monitors, reaching several GB after a few days. Any long-running OpenGL ES/EGL client is
affected. Quickshell (Qt Quick on OpenGL) leaked the same way.

The same reproducer on **595.112.07** shows no growth, so this is a regression between
595 and 620.

## System

- GPU: GeForce RTX 4070, three monitors, DRM/KMS (no X server)
- Driver: 620.73.04 open kernel modules (`nvidia-driver-620-open`); compared with 595.112.07 open
- OS: Ubuntu 26.04.1 LTS, kernel 7.0.0-48-generic, AMD Ryzen 7 5800X
- Client: a wlroots 0.19.2 / SceneFX 0.4.1 compositor using GLES2 through EGL on GBM

## Calls that append an entry (620.73.04)

Measured per call in small raw-EGL tests:

| Call | Growth per call |
|---|---|
| `eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT)` (unbinding) | ~24 B |
| `eglCreateSyncKHR(EGL_SYNC_NATIVE_FENCE_ANDROID)` + `eglDupNativeFenceFDANDROID` | ~6-23 B |
| `eglWaitSyncKHR` / `eglClientWaitSyncKHR` on an imported sync_file | ~16-22 B |
| `glFinish` | ~22 B |
| `glEGLImageTargetTexture2DOES` on an image that is being sampled | ~7 B |

How the growth was seen: an `LD_PRELOAD` malloc logger. The vector is reallocated in
`libnvidia-eglcore.so` (malloc of a new block 1.5x larger, copy, free of the old one). The
call that crosses the capacity varies (`eglMakeCurrent`, `eglCreateSyncKHR`,
`glEGLImageTargetTexture2DOES`), which shows that they all append to the same vector.
Example sizes from one compositor session: 1474704 → 2212064 → 3318096 → 4977152 bytes in
about 150 seconds.

## Reproduce

```sh
gcc -O2 egl-leak-test.c -o egl-leak-test -lEGL -lGLESv2 -lgbm
./egl-leak-test 200000
```

After 1000 warm-up iterations, the test prints heap use (`mallinfo2` in-use plus mmapped)
every N/4 iterations of: make current → clear an FBO → native fence + dup fd → unbind context.

- 620.73.04: earlier raw-EGL tests of this same per-frame pattern grew ~24 B per iteration,
  linearly and without limit. (This exact file was written after the switch to 595, so its
  output on 620 still needs to be captured before the report is sent.)
- 595.112.07: flat, `+0.0 B/frame` at every step over 400000 iterations:

```
start:              heap   7375536 bytes
after  100000 frames: heap   7376208 bytes (+0.0 B/frame)
after  200000 frames: heap   7376208 bytes (+0.0 B/frame)
after  300000 frames: heap   7376208 bytes (+0.0 B/frame)
after  400000 frames: heap   7376208 bytes (+0.0 B/frame)
```

A compositor on 595.112.07 stayed at 216 MB for the whole 3-minute check (+28 KB). On 620 the
same session grew about 12 MB in 3 minutes, even with the mitigations below in place.

## Expected

Per-call bookkeeping for completed submissions should be released, or at least reused, so
memory stays flat for a client that runs indefinitely.

## Mitigations used in Ultimit (they reduce the leak, they don't fix it)

- SceneFX: skip `eglWaitSyncKHR` when the client's acquire fence has already signalled (checked
  by `poll` with a zero timeout), skip re-binding the EGLImage of the compositor's own render
  targets, and keep the context current between passes instead of unbinding it after each one
  (`scripts/patches/scenefx-nvidia-wait-leak.patch`). This cut growth from ~44 to ~6 B/frame.
- Quickshell: `QSG_RHI_BACKEND=vulkan` (the Vulkan path doesn't leak). Only on 620: on 595 every new shell window stalls ~15 s in `vkCreateDevice`, so `ultimit-session` ignores it on other NVIDIA drivers.
- Using driver 595 avoids the leak entirely.
