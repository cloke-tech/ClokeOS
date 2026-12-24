package android.media;

public final class PlaybackParams {
	private float speed = 1, pitch = 1;
	private int fallback;

	public PlaybackParams allowDefaults() { return this; }
	public PlaybackParams setAudioFallbackMode(int mode) { fallback = mode; return this; }
	public int getAudioFallbackMode() { return fallback; }
	public PlaybackParams setSpeed(float speed) { this.speed = speed; return this; }
	public float getSpeed() { return speed; }
	public PlaybackParams setPitch(float pitch) { this.pitch = pitch; return this; }
	public float getPitch() { return pitch; }
}
