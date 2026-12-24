package android.print;

public final class PrintAttributes {
	public static final int COLOR_MODE_MONOCHROME = 1, COLOR_MODE_COLOR = 2;

	public static final class MediaSize {
		public static final MediaSize ISO_A4 = new MediaSize(), ISO_A5 = new MediaSize(), NA_LETTER = new MediaSize();
		public static final MediaSize UNKNOWN_PORTRAIT = new MediaSize(), UNKNOWN_LANDSCAPE = new MediaSize();
	}

	public static final class Margins {
		public static final Margins NO_MARGINS = new Margins(0, 0, 0, 0);

		public Margins(int left, int top, int right, int bottom) {}
	}

	public static final class Resolution {
		public Resolution(String id, String label, int horizontal, int vertical) {}
	}

	public static final class Builder {
		public Builder setMediaSize(MediaSize size) {
			return this;
		}

		public Builder setMinMargins(Margins margins) {
			return this;
		}

		public Builder setResolution(Resolution resolution) {
			return this;
		}

		public Builder setColorMode(int mode) {
			return this;
		}

		public PrintAttributes build() {
			return new PrintAttributes();
		}
	}
}
