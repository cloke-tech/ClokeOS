package android.media;

public interface AudioRouting {
	public interface OnRoutingChangedListener {
		void onRoutingChanged(AudioRouting router);
	}
}
