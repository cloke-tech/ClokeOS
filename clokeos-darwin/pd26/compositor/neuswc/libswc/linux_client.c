/* swc: libswc/linux_client.c
 *
 * Copyright (c) 2026 cloke-tech
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

#include "linux_client.h"

#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <wayland-server.h>
#ifdef __APPLE__
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/un.h>
#endif

/* Linux-Programme laufen als /usr/bin/tux oder als Kopie davon in einer App, die tux-app angelegt hat. */
bool
client_is_linux(struct wl_client *client)
{
#ifdef __APPLE__
	int mib[3] = {CTL_KERN, KERN_PROCARGS2, 0};
	char buf[4096], path[1100];
	size_t size = sizeof(buf) - 1;
	socklen_t length = sizeof(pid_t);
	const char *exe = buf + sizeof(int), *app;
	pid_t pid = 0;

	if (getsockopt(wl_client_get_fd(client), SOL_LOCAL, LOCAL_PEERPID, &pid, &length) != 0 || pid <= 0)
		return false;
	mib[2] = pid;
	if (sysctl(mib, 3, buf, &size, NULL, 0) != 0 || size <= sizeof(int))
		return false;
	buf[size] = '\0';
	if (strcmp(exe, "/usr/bin/tux") == 0)
		return true;
	if (!(app = strstr(exe, ".app/Contents/MacOS/")))
		return false;
	snprintf(path, sizeof(path), "%.*s/Contents/Resources/tux-command", (int)(app + 4 - exe), exe);
	return access(path, F_OK) == 0;
#else
	return true;
#endif
}
