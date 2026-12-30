// What the denoiser must do when Open Image Denoise does not start. Built twice: with -DSTUB it is
// a library that never gives a device, without it the test that loads that library.
#ifdef STUB
void *oidnNewDevice(int kind) { (void)kind; return 0; }
int oidnGetDeviceError(void *device, const char **why) { (void)device; *why="the stub says no"; return 1; }
#define NEVER(name) void name(void) { __builtin_trap(); }
NEVER(oidnCommitDevice) NEVER(oidnReleaseDevice) NEVER(oidnNewFilter) NEVER(oidnSetSharedFilterImage)
NEVER(oidnSetFilterBool) NEVER(oidnSetFilterInt) NEVER(oidnCommitFilter) NEVER(oidnExecuteFilter)
NEVER(oidnReleaseFilter)
#else
#define _GNU_SOURCE
#include "trace/oidn.c"
#include <assert.h>

static void *other_frame(void *unused) { oidn_fail("another frame","another reason"); return unused; }

int main(void) {
  const char *path=getenv("BLOODSHOT_OIDN_LIB"),*first=NULL;
  for (int i=0;i<3;i++) first=oidn_start();
  assert(first && strstr(first,"the stub says no"));
  pthread_t t;
  assert(!pthread_create(&t,NULL,other_frame,NULL) && !pthread_join(t,NULL));
  assert(strstr(first,"the stub says no") && "one frame's reason must survive another frame's failure");
  // Three starts opened the library once. Take that one back, and nobody holds it any more.
  dlclose(oidn.lib);
  assert(!dlopen(path,RTLD_NOW|RTLD_NOLOAD) && "a failed start must not leave another handle behind");
  puts("ok a library that does not start: its reason is kept, its handle is not lost");
}
#endif
