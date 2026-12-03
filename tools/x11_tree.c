#include <X11/Xlib.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
    Display *d = XOpenDisplay(NULL);
    if (!d) return 1;
    Window w = (Window)strtoul(argv[1], NULL, 16);
    Window root, parent, *children;
    unsigned int nchildren;
    XWindowAttributes attr;
    if (XGetWindowAttributes(d, w, &attr))
    {
        printf("Window 0x%lx: x=%d, y=%d, w=%d, h=%d, map_state=%d (IsUnmapped=0, IsUnviewable=1, IsViewable=2)\n",
               w, attr.x, attr.y, attr.width, attr.height, attr.map_state);
    }
    if (XQueryTree(d, w, &root, &parent, &children, &nchildren))
    {
        printf("  Root=0x%lx, Parent=0x%lx, nchildren=%u\n", root, parent, nchildren);
        if (children) XFree(children);
    }
    XCloseDisplay(d);
    return 0;
}
