// ClokeOS: ATLs Fassung vergisst die Farbe; EditText zeigt sie an
package android.text.style;

public class BackgroundColorSpan extends CharacterStyle {
	private final int color;

	public BackgroundColorSpan(int color) {
		this.color = color;
	}

	public int getBackgroundColor() {
		return color;
	}
}
