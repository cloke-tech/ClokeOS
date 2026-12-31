// phone.c: siehe phone.h
#include "phone.h"

#include <Block.h>
#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <math.h>
#include <net/if.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define MOST 8                          // Verbindungen gleichzeitig
#define PHOTO (40u << 20)
#define HEAD 8192
#define PATIENCE 60                     // so viele Sekunden darf eine Anfrage höchstens brauchen

struct phone {
    int fd, stop[2];                    // stop: Leitung, die alle Fäden weckt
    char key[33], address[96], *page;
    phone_answer answer;
    pthread_t listener;
    pthread_mutex_t lock;
    pthread_cond_t idle;
    int open;
};

struct talk { struct phone *p; int fd; double until; };

static double now(void)
{
    struct timespec t;

    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static bool ready(const struct talk *t, short what)          // false: Zeit um, Gegenseite weg oder der Assistent geht zu
{
    struct pollfd f[2] = { { t->fd, what, 0 }, { t->p->stop[0], POLLIN, 0 } };
    double left = t->until - now();

    if (left <= 0 || poll(f, 2, (int)(left * 1000)) <= 0 || f[1].revents)
        return false;
    return (f[0].revents & what) != 0;
}

static bool send_all(const struct talk *t, const char *data, size_t length)
{
    while (length > 0) {
        ssize_t n;

        if (!ready(t, POLLOUT))
            return false;
        n = send(t->fd, data, length, 0);
        if (n < 0 && (errno == EINTR || errno == EAGAIN))
            continue;
        if (n <= 0)
            return false;
        data += n;
        length -= (size_t)n;
    }
    return true;
}

static ssize_t take(const struct talk *t, void *data, size_t room)
{
    for (;;) {
        ssize_t n;

        if (!ready(t, POLLIN))
            return -1;
        n = recv(t->fd, data, room, 0);
        if (n < 0 && (errno == EINTR || errno == EAGAIN))
            continue;
        return n;
    }
}

static void reply(const struct talk *t, const char *status, const char *kind, const char *body)
{
    char head[640];
    int n = snprintf(head, sizeof(head),
                     "HTTP/1.1 %s\r\nContent-Type: %s; charset=utf-8\r\nContent-Length: %zu\r\nConnection: close\r\nCache-Control: no-store\r\n"
                     "Referrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n"
                     "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'\r\n\r\n",
                     status, kind, strlen(body));

    if (send_all(t, head, (size_t)n))
        send_all(t, body, strlen(body));
}

// Wert einer Kopfzeile, ohne auf Groß und Klein zu achten; NULL, wenn sie fehlt
static const char *header(const char *head, const char *name)
{
    size_t n = strlen(name);

    for (const char *line = strstr(head, "\r\n"); line != NULL; line = strstr(line, "\r\n")) {
        line += 2;
        if (strncasecmp(line, name, n) == 0 && line[n] == ':') {
            line += n + 1;
            while (*line == ' ')
                line++;
            return line;
        }
    }
    return NULL;
}

static void serve(const struct talk *t)
{
    const struct phone *p = t->p;
    char head[HEAD + 1], *end = NULL, *path, *query, *rest, *line;
    size_t have = 0, length = 0, over;
    uint8_t *body = NULL;
    const char *value;
    unsigned differ = 0;
    bool post;

    while (end == NULL) {
        ssize_t n = have < HEAD ? take(t, head + have, HEAD - have) : -1;

        if (n <= 0)
            return;
        have += (size_t)n;
        end = memmem(head, have, "\r\n\r\n", 4);              // dahinter kann schon das Foto beginnen
    }
    if (memchr(head, 0, (size_t)(end - head)) != NULL)
        return;
    over = have - (size_t)(end + 4 - head);
    end[2] = 0;                         // die letzte Kopfzeile behält ihr Zeilenende
    post = strncmp(head, "POST /", 6) == 0;
    if (!post && strncmp(head, "GET /", 5) != 0) {
        reply(t, "405 Method Not Allowed", "text/plain", "");
        return;
    }
    path = strchr(head, '/') + 1;
    line = strstr(path, "\r\n");
    rest = strchr(path, ' ');
    if (rest == NULL || rest > line || strncmp(rest, " HTTP/1.", 8) != 0) {
        reply(t, "400 Bad Request", "text/plain", "");
        return;
    }
    // der Schlüssel, ohne dass die Dauer etwas über ihn verrät
    for (int i = 0; i < 32; i++)
        differ |= (unsigned)(path + i < rest ? path[i] : 0) ^ (unsigned)p->key[i];
    if (differ || (path[32] != '/' && path[32] != ' ' && path[32] != '?')) {
        reply(t, "404 Not Found", "text/plain", "");
        return;
    }
    if (post) {
        size_t most = strncmp(path + 32, "/photo", 6) == 0 ? PHOTO : 4096;
        char *after = NULL;
        unsigned long long said;

        value = header(head, "Content-Length");
        said = value != NULL && isdigit((unsigned char)*value) ? strtoull(value, &after, 10) : most + 1ull;
        if (said > most) {
            reply(t, "413 Content Too Large", "text/plain", "");
            return;
        }
        length = (size_t)said;
        body = malloc(length + 1);
        if (body == NULL)
            return;
        over = over > length ? length : over;
        memcpy(body, end + 4, over);
        value = header(head, "Expect");
        if (value != NULL && strncasecmp(value, "100-continue", 12) == 0 && over < length && !send_all(t, "HTTP/1.1 100 Continue\r\n\r\n", 25))
            goto out;
        while (over < length) {
            ssize_t n = take(t, body + over, length - over);

            if (n <= 0)
                goto out;
            over += (size_t)n;
        }
        body[length] = 0;
    }
    *rest = 0;
    query = strchr(path, '?');
    if (query != NULL)
        *query++ = 0;
    if (path[32] == 0 || strcmp(path + 32, "/") == 0) {
        reply(t, "200 OK", "text/html", p->page);
    } else {
        char *text = p->answer(path + 33, query != NULL ? query : "", body, length);

        reply(t, text != NULL ? "200 OK" : "404 Not Found", text != NULL ? "application/json" : "text/plain", text != NULL ? text : "");
        free(text);
    }
out:
    free(body);
}

static void *talking(void *arg)
{
    struct talk *t = arg;
    struct phone *p = t->p;
    uint8_t rest[512];

    serve(t);
    // sagen, dass nichts mehr kommt, und kurz abwarten: wer mit ungelesenen Daten schließt, verwirft die Antwort
    shutdown(t->fd, SHUT_WR);
    t->until = now() + 1;
    for (int i = 0; i < 64 && take(t, rest, sizeof(rest)) > 0; i++)
        ;
    close(t->fd);
    free(t);
    pthread_mutex_lock(&p->lock);
    p->open--;
    pthread_cond_signal(&p->idle);
    pthread_mutex_unlock(&p->lock);
    return NULL;
}

static void *listening(void *arg)
{
    struct phone *p = arg;

    for (;;) {
        struct pollfd f[2] = { { p->fd, POLLIN, 0 }, { p->stop[0], POLLIN, 0 } };
        struct talk *t;
        pthread_attr_t a;
        pthread_t one;
        int fd, yes = 1;
        bool room;

        if (poll(f, 2, -1) < 0 && errno != EINTR)
            break;
        if (f[1].revents)
            break;
        if (!(f[0].revents & POLLIN) || (fd = accept(p->fd, NULL, NULL)) < 0)
            continue;
        pthread_mutex_lock(&p->lock);
        room = p->open < MOST;
        p->open += room;
        pthread_mutex_unlock(&p->lock);
        t = room ? malloc(sizeof(*t)) : NULL;
        if (t == NULL) {
            close(fd);
            pthread_mutex_lock(&p->lock);
            p->open -= room;
            pthread_mutex_unlock(&p->lock);
            continue;
        }
        fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
        fcntl(fd, F_SETFD, FD_CLOEXEC);
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof(yes));
        *t = (struct talk){ p, fd, now() + PATIENCE };
        pthread_attr_init(&a);
        pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
        pthread_attr_setstacksize(&a, 1 << 20);
        if (pthread_create(&one, &a, talking, t) != 0) {
            close(fd);
            free(t);
            pthread_mutex_lock(&p->lock);
            p->open--;
            pthread_mutex_unlock(&p->lock);
        }
        pthread_attr_destroy(&a);
    }
    return NULL;
}

// die Adresse, unter der andere im Netz diesen Rechner erreichen: die der Standardroute, sonst die erste brauchbare
static bool own_address(struct in_addr *out)
{
    struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = htons(9) }, me;
    struct ifaddrs *all = NULL;
    socklen_t n = sizeof(me);
    int s = socket(AF_INET, SOCK_DGRAM, 0);
    bool found = false;

    // Verbinden schickt bei UDP nichts, es wählt nur den Weg; 192.0.2.1 gehört niemandem
    inet_pton(AF_INET, "192.0.2.1", &to.sin_addr);
    if (s >= 0 && connect(s, (struct sockaddr *)&to, sizeof(to)) == 0 && getsockname(s, (struct sockaddr *)&me, &n) == 0 &&
        me.sin_addr.s_addr != 0 && (ntohl(me.sin_addr.s_addr) >> 24) != 127) {
        *out = me.sin_addr;
        found = true;
    }
    if (s >= 0)
        close(s);
    if (found || getifaddrs(&all) != 0)
        return found;
    for (int round = 0; round < 2 && !found; round++)       // zuletzt auch selbst vergebene (169.254)
        for (struct ifaddrs *i = all; i != NULL && !found; i = i->ifa_next) {
            uint32_t a;

            if (i->ifa_addr == NULL || i->ifa_addr->sa_family != AF_INET || !(i->ifa_flags & IFF_UP) || i->ifa_flags & (IFF_LOOPBACK | IFF_POINTOPOINT))
                continue;
            a = ntohl(((struct sockaddr_in *)(void *)i->ifa_addr)->sin_addr.s_addr);
            if (a != 0 && (round == 1 || a >> 16 != 0xa9fe)) {
                out->s_addr = htonl(a);
                found = true;
            }
        }
    freeifaddrs(all);
    return found;
}

struct phone *phone_open(const char *page, phone_answer answer)
{
    struct sockaddr_in me = { .sin_family = AF_INET };
    struct phone *p;
    socklen_t n = sizeof(me);
    char text[INET_ADDRSTRLEN];
    uint8_t random[16];

    if (!own_address(&me.sin_addr) || (p = calloc(1, sizeof(*p))) == NULL)
        return NULL;
    p->stop[0] = p->stop[1] = -1;
    p->fd = socket(AF_INET, SOCK_STREAM, 0);
    if (p->fd < 0 || bind(p->fd, (struct sockaddr *)&me, sizeof(me)) != 0 || listen(p->fd, 8) != 0 ||
        getsockname(p->fd, (struct sockaddr *)&me, &n) != 0 || pipe(p->stop) != 0 || (p->page = strdup(page)) == NULL)
        goto bad;
    fcntl(p->fd, F_SETFL, fcntl(p->fd, F_GETFL) | O_NONBLOCK);
    for (int i = 0; i < 3; i++)
        fcntl(i < 2 ? p->stop[i] : p->fd, F_SETFD, FD_CLOEXEC);
    arc4random_buf(random, sizeof(random));
    for (int i = 0; i < 16; i++)
        snprintf(p->key + i * 2, 3, "%02x", random[i]);
    inet_ntop(AF_INET, &me.sin_addr, text, sizeof(text));
    snprintf(p->address, sizeof(p->address), "http://%s:%u/%s", text, ntohs(me.sin_port), p->key);
    p->answer = Block_copy(answer);
    pthread_mutex_init(&p->lock, NULL);
    pthread_cond_init(&p->idle, NULL);
    if (pthread_create(&p->listener, NULL, listening, p) == 0)
        return p;
    Block_release(p->answer);
bad:
    for (int i = 0; i < 2; i++)
        if (p->stop[i] >= 0)
            close(p->stop[i]);
    if (p->fd >= 0)
        close(p->fd);
    free(p->page);
    free(p);
    return NULL;
}

const char *phone_address(const struct phone *p)
{
    return p->address;
}

void phone_close(struct phone *p)
{
    if (p == NULL)
        return;
    close(p->stop[1]);                  // ab jetzt ist stop[0] für alle lesbar
    pthread_join(p->listener, NULL);
    pthread_mutex_lock(&p->lock);
    while (p->open > 0)
        pthread_cond_wait(&p->idle, &p->lock);
    pthread_mutex_unlock(&p->lock);
    close(p->stop[0]);
    close(p->fd);
    Block_release(p->answer);
    pthread_mutex_destroy(&p->lock);
    pthread_cond_destroy(&p->idle);
    free(p->page);
    free(p);
}

double phone_number(const char *query, const char *name, double low, double high, double otherwise)
{
    size_t n = strlen(name);

    for (const char *at = query; at != NULL && *at; at = strchr(at, '&') != NULL ? strchr(at, '&') + 1 : NULL)
        if (strncmp(at, name, n) == 0 && at[n] == '=') {
            double v = strtod(at + n + 1, NULL);

            return isfinite(v) ? v < low ? low : v > high ? high : v : otherwise;
        }
    return otherwise;
}
