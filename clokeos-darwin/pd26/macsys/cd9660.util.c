// cd9660.util: sagt diskarbitrationd, ob auf einem Datenträger ein ISO-9660-Dateisystem liegt, und wie es heißt. PureDarwin hat den
// Treiber (cd9660.kext) und mount -t cd9660, aber dieses Programm nicht; deshalb blieben CDs und .iso-Dateien ungemountet.
//
//   cd9660.util -p <bsdname> [removable|fixed] [readonly|writable]     Name auf die Ausgabe, Ende FSUR_RECOGNIZED
//
// Der Name kommt aus Joliet (Umlaute, Kleinbuchstaben), wenn es das gibt, sonst aus dem ISO-Kopf.
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/loadable_fs.h>
#include <unistd.h>

#define SECTOR 2048

// Namen sind mit Leerzeichen aufgefüllt; "/" und ":" gehen nicht als Ordner unter /Volumes
static void show(char *s)
{
    size_t n = strlen(s);

    while (n > 0 && s[n - 1] == ' ')
        s[--n] = 0;
    for (char *p = s; *p != 0; p++)
        if (*p == '/' || *p == ':' || (unsigned char)*p < ' ')
            *p = '-';
    puts(s);
}

int main(int argc, char **argv)
{
    uint8_t d[SECTOR] __attribute__((aligned(16)));
    char path[1024], name[128] = "", joliet[128] = "";
    int fd, found = 0;

    if (argc < 3 || argv[1][0] != '-' || argv[1][1] != FSUC_PROBE)
        return FSUR_INVAL;
    snprintf(path, sizeof(path), "/dev/r%s", argv[2]);
    if ((fd = open(path, O_RDONLY)) < 0 && (fd = open(argv[2], O_RDONLY)) < 0)
        return FSUR_UNRECOGNIZED;
    for (int i = 16; i < 32; i++) {
        if (pread(fd, d, SECTOR, (off_t)i * SECTOR) != SECTOR || memcmp(d + 1, "CD001", 5) != 0 || d[0] == 255)
            break;
        if (d[0] == 1) {
            found = 1;
            snprintf(name, sizeof(name), "%.32s", (const char *)d + 40);
        } else if (d[0] == 2 && d[88] == '%' && d[89] == '/' && strchr("@CE", d[90]) != NULL && d[90] != 0) {
            char *o = joliet;

            for (int k = 40; k < 72; k += 2) {
                unsigned c = (unsigned)d[k] << 8 | d[k + 1];

                if (c == 0)
                    break;
                if (c < 0x80) {
                    *o++ = (char)c;
                } else if (c < 0x800) {
                    *o++ = (char)(0xc0 | c >> 6);
                    *o++ = (char)(0x80 | (c & 0x3f));
                } else {
                    *o++ = (char)(0xe0 | c >> 12);
                    *o++ = (char)(0x80 | (c >> 6 & 0x3f));
                    *o++ = (char)(0x80 | (c & 0x3f));
                }
            }
            *o = 0;
        }
    }
    close(fd);
    if (!found)
        return FSUR_UNRECOGNIZED;
    show(strspn(joliet, " ") < strlen(joliet) ? joliet : strspn(name, " ") < strlen(name) ? name : strcpy(name, "CD"));
    return FSUR_RECOGNIZED;
}
