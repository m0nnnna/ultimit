// Standalone NVIDIA EGL leak test (no compositor, no wlroots).
// Each loop iteration does what a Wayland compositor does once per frame: make the context
// current, draw (a clear), create a native fence + dup its fd, then unbind the context.
// On 620.73.04 a vector inside libnvidia-eglcore grows ~24 B per iteration and is never
// shrunk; on 595.112.07 heap growth stays flat.
//   build: gcc -O2 egl-leak-test.c -o egl-leak-test -lEGL -lGLESv2 -lgbm
//   run:   ./egl-leak-test 200000        (NODE=/dev/dri/renderD129 to pick another GPU)
#include <stdio.h>
#include <stdlib.h>
#include <fcntl.h>
#include <unistd.h>
#include <malloc.h>
#include <gbm.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
int main(int argc, char **argv) {
	int n = argc > 1 ? atoi(argv[1]) : 100000;
	const char *node = getenv("NODE") ? getenv("NODE") : "/dev/dri/renderD128";
	int fd = open(node, O_RDWR); struct gbm_device *gbm = gbm_create_device(fd);
	PFNEGLGETPLATFORMDISPLAYEXTPROC gpd = (void*)eglGetProcAddress("eglGetPlatformDisplayEXT");
	EGLDisplay d = gpd(EGL_PLATFORM_GBM_KHR, gbm, NULL);
	if (!eglInitialize(d, NULL, NULL)) { puts("init fail"); return 1; }
	printf("%s\n", eglQueryString(d, EGL_VENDOR));
	eglBindAPI(EGL_OPENGL_ES_API);
	EGLint ca[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
	EGLContext c = eglCreateContext(d, EGL_NO_CONFIG_KHR, EGL_NO_CONTEXT, ca);
	PFNEGLCREATESYNCKHRPROC cs = (void*)eglGetProcAddress("eglCreateSyncKHR");
	PFNEGLDESTROYSYNCKHRPROC ds = (void*)eglGetProcAddress("eglDestroySyncKHR");
	PFNEGLDUPNATIVEFENCEFDANDROIDPROC dup = (void*)eglGetProcAddress("eglDupNativeFenceFDANDROID");
	eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, c);
	GLuint rb, fb; glGenRenderbuffers(1,&rb); glBindRenderbuffer(GL_RENDERBUFFER, rb);
	glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA4, 256, 256);
	glGenFramebuffers(1,&fb); glBindFramebuffer(GL_FRAMEBUFFER, fb);
	glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, rb);
	/* Warm up first so one-time driver allocations don't count, then report heap use
	   (in-use + mmapped) every n/4 iterations. A leak shows as steady growth per step. */
	size_t prev = 0;
	for (int i = 0; i <= n + 1000; i++) {
		if (i >= 1000 && (i - 1000) % (n / 4) == 0) {
			struct mallinfo2 m = mallinfo2(); size_t cur = m.uordblks + m.hblkhd;
			if (prev) printf("after %7d frames: heap %9zu bytes (%+.1f B/frame)\n", i - 1000, cur,
				((double)cur - (double)prev) / (n / 4));
			else printf("start:              heap %9zu bytes\n", cur);
			prev = cur;
		}
		if (i == n + 1000) break;
		eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, c);
		glBindFramebuffer(GL_FRAMEBUFFER, fb);
		glClearColor(i&1, 0, 0, 1); glClear(GL_COLOR_BUFFER_BIT);
		EGLSyncKHR s = cs(d, EGL_SYNC_NATIVE_FENCE_ANDROID, NULL);
		glFlush(); int f = dup(d, s); ds(d, s); if (f >= 0) close(f);
		eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
	}
	return 0;
}
