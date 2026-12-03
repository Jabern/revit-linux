#include <X11/Xlib.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
    if (argc < 5)
    {
        printf("Usage: x11_reparent <child_xid> <parent_xid> <x> <y>\n");
        return 1;
    }
    Window child = (Window)strtoul(argv[1], NULL, 16);
    Window parent = (Window)strtoul(argv[2], NULL, 16);
    int x = atoi(argv[3]);
    int y = atoi(argv[4]);

    Display *d = XOpenDisplay(NULL);
    if (!d) return 2;

    printf("Reparenting child 0x%lx into parent 0x%lx at %d,%d...\n", child, parent, x, y);
    XReparentWindow(d, child, parent, x, y);
    XMapRaised(d, child);
    XFlush(d);
    XSync(d, False);
    printf("Window reparented and mapped successfully!\n");

    XCloseDisplay(d);
    return 0;
}
