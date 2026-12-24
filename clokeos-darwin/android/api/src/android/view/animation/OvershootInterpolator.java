// ClokeOS: bei ATL ein leeres Gerüst
package android.view.animation;

import android.content.Context;
import android.util.AttributeSet;

public class OvershootInterpolator extends BaseInterpolator {
	private final float tension;

	public OvershootInterpolator() {
		this(2);
	}

	public OvershootInterpolator(float tension) {
		this.tension = tension;
	}

	public OvershootInterpolator(Context context, AttributeSet attrs) {
		this(2);
	}

	@Override
	public float getInterpolation(float t) {
		t -= 1;
		return t * t * ((tension + 1) * t + tension) + 1;
	}
}
