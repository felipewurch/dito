// Dito Downloader: a separate program, because Dito itself can't use the internet.
// Dito asks macOS to open it, and it runs "dito fetch" without access to the recordings.
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(void) {
    char raw[PATH_MAX], tools[PATH_MAX], tool[PATH_MAX], recordings[PATH_MAX];
    uint32_t size = sizeof raw;
    if (_NSGetExecutablePath(raw, &size) || !realpath(raw, tools)) return 1;
    for (int i = 0; i < 4; i++) { // Tools/Dito Downloader.app/Contents/MacOS/downloader
        char *up = dirname(tools);
        if (up != tools) snprintf(tools, sizeof tools, "%s", up);
    }
    if (snprintf(tool, sizeof tool, "%s/dito", tools) >= (int)sizeof tool) return 1;
    if (snprintf(recordings, sizeof recordings, "RECORDINGS=%s/Recordings", dirname(tools)) >= (int)sizeof recordings) return 1;
    execl("/usr/bin/sandbox-exec", "sandbox-exec", "-D", recordings, "-p",
          "(version 1)(allow default)(deny file-read* file-write* (subpath (param \"RECORDINGS\")))",
          "/bin/zsh", tool, "fetch", (char *)NULL);
    return 1;
}
