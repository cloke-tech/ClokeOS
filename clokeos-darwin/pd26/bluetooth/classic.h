// classic.h - klassisches Bluetooth (BR/EDR) neben NimBLE: Kopfhörer, ihre Tasten, ihr Ton und das, was AirPods mehr können
//
// Alles hier läuft auf einer einzigen seriellen Warteschlange (btq). Ausnahmen stehen dabei: mux_rx kommt vom Lesethread,
// mux_le_cmd von NimBLEs Thread, audio.c hat einen eigenen Thread für den Takt von coreaudiod.
#ifndef CLOKE_CLASSIC_H
#define CLOKE_CLASSIC_H

#include <dispatch/dispatch.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "pdbt.h"
#include "sbc.h"

#define LE16(p) ((uint16_t)((p)[0] | (p)[1] << 8))
#define BE16(p) ((uint16_t)((p)[0] << 8 | (p)[1]))
#define LOBYTE(v) (uint8_t)((v) & 0xff)
#define HIBYTE(v) (uint8_t)((v) >> 8 & 0xff)

extern dispatch_queue_t btq;
void bt_after(int ms, void *ctx, void (*fn)(void *));

// ---- hci_mux.c: ein Controller, zwei Hosts ----
typedef void (*hci_done)(void *ctx, int status, const uint8_t *ret, int len);   // status: HCI-Fehler oder -errno
void mux_cmd(uint16_t op, const void *p, int len, hci_done done, void *ctx);
int mux_rx(uint8_t *h4, int n);                       // Lesethread: was für NimBLE übrig bleibt, 0 = nichts
int mux_le_cmd(const void *cmd, size_t len);          // NimBLEs Thread
void mux_synced(void);
extern bool mux_shared;                               // LE und BR/EDR teilen sich die Sendepuffer

// ---- snoop.c: Mitschnitt im btsnoop-Format, Schlüssel sind geschwärzt ----
int snoop_open(const char *path);
void snoop(uint8_t type, bool rx, const uint8_t *pkt, size_t len);

// ---- Geräte (cgap.c) ----
enum link_state { L_IDLE, L_PAGING, L_LINK, L_CRYPT, L_UP, L_CLOSING };

struct txpkt;
struct chan;
struct dev;

struct a2dp {
	struct chan *sig, *media;
	uint8_t st, tid, want;        // want: Signal, auf dessen Antwort wir warten
	uint8_t seps[16], nseps, idx, remote;
	uint8_t cfg[4], caps[4];
	bool acp;                     // die Gegenstelle hat eingerichtet
	bool play, attached;
	int rate;
	struct sbc enc;
	uint16_t seq;
	uint32_t ts;
	float pcm[2 * 128 * 16];
	int fill;
	uint64_t sent, dropped;
	int delay;                    // Zehntelmillisekunden, von der Gegenstelle gemeldet
};

struct avrcp {
	struct chan *ch;
	uint8_t tid;
	bool absvol, volreg, playreg;
	uint8_t playreg_tid;
	int volume;                   // 0..127, -1 unbekannt
};

struct aap {
	struct chan *ch;
	bool ready;
	int level[4];                 // links, rechts, Etui, einteilig; -1 unbekannt
	bool charging[4];
	int mode, adaptive, ear[2], conv, ear_on, allow_off;   // -1: noch nicht gemeldet
	bool tracking, posed;
	int cal, neutral[3];
	int32_t calsum[3];
	float yaw, pitch;
	char model[24], fw[32];
};

struct dev {
	uint8_t addr[6];              // wie in HCI, das niederwertigste Byte zuerst
	char name[64];
	uint32_t cod;
	int8_t rssi;
	uint8_t psrm;
	uint16_t clkoff;
	bool used, seen, bonded, named, naming;
	uint8_t key[16], key_type;
	uint32_t last;                // Zeitpunkt der letzten Verbindung
	uint16_t vid, pid;            // aus dem Geräteausweis (SDP, PnP)
	// Verbindung
	enum link_state st;
	uint16_t handle;
	bool enc, in, authing, pairing, want, sniff;
	uint8_t iocap, retries;
	char error[80];
	struct chan *chans;
	struct txpkt *cur, *ctl, *med;
	int nmed, inflight;
	uint8_t *rx;
	int rxlen, rxneed;
	uint8_t sigid;
	uint16_t nextcid;
	// Dienste
	bool sink, remote_ctl;
	struct a2dp a;
	struct avrcp v;
	struct aap p;
	// Einstellungen, die am Gerät hängen
	int spatial;                  // 0 aus, 1 fest, 2 mit Kopfverfolgung
	bool autopause;
};

#define MAXDEV 40
extern struct dev devs[MAXDEV];
extern bool bt_power, bt_ready, bt_scanning, bt_classic, bt_asleep;
extern uint8_t bt_addr[6];
extern struct { struct dev *d; int kind; uint32_t code; } bt_ask;   // kind: 1 Zahl vergleichen, 2 Zahl am Gerät eintippen

void dev_after(struct dev *d, int ms, void (*fn)(struct dev *));   // verfällt, wenn sich die Verbindung ändert
void classic_start(void);         // einmal, vor dem Lesethread
void classic_reset(void);         // NimBLE setzt den Controller zurück
void classic_packet(uint8_t *h4, int n);
struct dev *dev_find(const uint8_t *addr);
struct dev *dev_by_handle(uint16_t h);
bool addr_parse(const char *s, uint8_t a[6]);
const char *addr_text(const uint8_t a[6], char b[18]);
void bt_set_power(bool on);
void bt_scan(bool on);
void bt_scan_next(void);
int bt_connect(struct dev *d, bool pair);
void bt_disconnect(struct dev *d);
void bt_forget(struct dev *d);
void bt_answer(bool yes);
void bt_authenticate(struct dev *d);
void bt_save(void);
void bt_sleep(bool asleep);
bool dev_is_airpods(const struct dev *d);
bool dev_is_audio(const struct dev *d);

// ---- l2cap.c ----
struct l2proto {
	uint16_t psm;
	const char *name;
	bool plain;                   // geht auch ohne Verschlüsselung (nur SDP)
	void (*open)(struct chan *c);
	void (*data)(struct chan *c, const uint8_t *p, int n);
	void (*closed)(struct chan *c);
};
struct chan {
	struct chan *next;
	struct dev *d;
	const struct l2proto *pr;
	uint16_t scid, dcid, mtu;
	uint8_t st, id;
	bool in, cfg_rx, cfg_tx, waiting;
};
extern const struct l2proto sdp_server, sdp_client, avdtp, avctp, aap_proto;
struct chan *l2_connect(struct dev *d, const struct l2proto *pr);
int l2_send(struct chan *c, const void *p, int n, bool media);
void l2_close(struct chan *c);
void l2_acl(struct dev *d, int pb, const uint8_t *p, int n);
void l2_down(struct dev *d);
void l2_secured(struct dev *d);
void l2_pump(void);
void l2_flush_media(struct dev *d);
extern int acl_len, acl_free;

// ---- sdp.c ----
void sdp_browse(struct dev *d, void (*done)(struct dev *d));

// ---- avdtp.c ----
void a2dp_start(struct dev *d);
void a2dp_play(struct dev *d, bool on);
void a2dp_pcm(struct dev *d, const float *s, int frames);
void a2dp_down(struct dev *d);

// ---- avrcp.c ----
void avrcp_start(struct dev *d);
void avrcp_volume(struct dev *d, float v);
void avrcp_playing(struct dev *d, bool playing);
void media_key(int key);          // AV/C-Tastennummer, siehe avrcp.c

// ---- aap.c ----
void aap_start(struct dev *d);
void aap_forget(struct dev *d);
int aap_set(struct dev *d, const char *key, int value);
int aap_rename(struct dev *d, const char *name);
void aap_track(struct dev *d, bool on);
const char *aap_model(const struct dev *d);
int aap_modes(const struct dev *d);          // Bitmaske 1 aus, 2 Geräuschunterdrückung, 4 Transparenz, 8 adaptiv
bool aap_tracks_head(const struct dev *d);

// ---- audio.c: der Ausgang in coreaudiod ----
void audio_attach(struct dev *d);
void audio_detach(struct dev *d);
void audio_pose(struct dev *d);
void audio_spatial(struct dev *d);
void audio_volume(struct dev *d, float v);   // die Lautstärke wurde am Kopfhörer geändert
void audio_own_volume(struct dev *d, bool own);   // regelt der Kopfhörer, gibt coreaudiod den Ton unverändert weiter
extern const char *audio_test_file;

// ---- api.c: Zustand und Befehle für Einstellungen und Kontrollzentrum ----
struct __sFILE;
void api_start(const char *path);
void api_controller(bool there);
void api_changed(void);
void api_le_scan(void);                      // eine Runde Suche nach LE-Geräten; danach ruft api.c bt_scan_next
void api_save_names(struct __sFILE *f);
void api_load_name(const char *line);
// von NimBLEs Thread
#define API_CLIENT 1000                      // "Client" in gap.c, dem ctl.c nichts schickt
void api_le_seen(const ble_addr_t *a, const char *name, int rssi);
void api_le_scan_done(void);
void api_le_pair(const ble_addr_t *a, long passkey, const char *error, bool done);
void api_le_bond(const ble_addr_t *a, const char *name, bool up);   // a NULL: die Liste fängt neu an
#define PD_ASLEEP 2                          // Zustand in org.clokeos.powerstate

#endif
