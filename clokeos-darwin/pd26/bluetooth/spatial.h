// spatial.h - Stereo wie aus zwei Lautsprechern im Raum, auf Wunsch dem Kopf nachgeführt
#ifndef CLOKE_SPATIAL_H
#define CLOKE_SPATIAL_H

#define SP_BUF 4096                    // Frames, eine Zweierpotenz
#define SP_PATHS 14                    // 2 direkte, 12 zurückgeworfene

struct spatial {
	int rate;
	float in[4][SP_BUF];               // links, rechts; dasselbe nach einer Wand (dumpfer)
	unsigned at;
	float wall[2];
	struct sp_path { int src; float dir[3], delay, gain; } path[SP_PATHS];
	struct sp_ear { float delay, b0, b1, a1, x1, y1; } ear[2][SP_PATHS];   // Zustand und Werte am Ende des letzten Blocks
	float tail[4][SP_BUF], damp[4];    // Nachhall
	int tlen[4];
	float yaw, pitch;                  // geglättet
	float mix;                         // 0 unverändert, 1 im Raum
	float level;                       // Begrenzer
};

void spatial_init(struct spatial *s, int rate);
// verändert pcm (Stereo) an Ort und Stelle; Winkel in Grad: yaw nach links positiv, pitch nach oben
void spatial_run(struct spatial *s, float *pcm, int frames, float yaw, float pitch, int on);

#endif
