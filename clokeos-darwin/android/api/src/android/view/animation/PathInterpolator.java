// ClokeOS: ATLs Fassung gibt nur die Zeit zurück. Die Kurve liegt hier als Folge von Punkten vor.
package android.view.animation;

import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.Path;
import android.util.AttributeSet;
import com.android.internal.R;
import java.util.Arrays;

public class PathInterpolator extends BaseInterpolator {
	private static final int STEPS = 64;
	private float[] xs = new float[STEPS + 1], ys = new float[STEPS + 1];
	private int n;

	public PathInterpolator(Path path) { // android.graphics.Path lässt sich in ATL nicht abtasten
		add(0, 0);
		add(1, 1);
	}

	public PathInterpolator(float x, float y) {
		this(x * 2 / 3, y * 2 / 3, x * 2 / 3 + 1f / 3, y * 2 / 3 + 1f / 3); // quadratische Kurve als kubische
	}

	public PathInterpolator(float x1, float y1, float x2, float y2) {
		add(0, 0);
		curve(x1, y1, x2, y2, 1, 1);
	}

	public PathInterpolator(Context context, AttributeSet attrs) {
		TypedArray a = context.obtainStyledAttributes(attrs, R.styleable.PathInterpolator);
		String path = a.getString(R.styleable.PathInterpolator_pathData);
		if (path != null) {
			parse(path);
		} else {
			add(0, 0);
			float x1 = a.getFloat(R.styleable.PathInterpolator_controlX1, 0), y1 = a.getFloat(R.styleable.PathInterpolator_controlY1, 0);
			if (a.hasValue(R.styleable.PathInterpolator_controlX2))
				curve(x1, y1, a.getFloat(R.styleable.PathInterpolator_controlX2, 1), a.getFloat(R.styleable.PathInterpolator_controlY2, 1), 1, 1);
			else
				curve(x1 * 2 / 3, y1 * 2 / 3, x1 * 2 / 3 + 1f / 3, y1 * 2 / 3 + 1f / 3, 1, 1);
		}
		a.recycle();
	}

	private void add(float x, float y) {
		if (n == xs.length) {
			xs = Arrays.copyOf(xs, n * 2);
			ys = Arrays.copyOf(ys, n * 2);
		}
		xs[n] = x;
		ys[n++] = y;
	}

	private void curve(float x1, float y1, float x2, float y2, float x3, float y3) {
		float x0 = xs[n - 1], y0 = ys[n - 1];
		for (int i = 1; i <= STEPS; i++) {
			float t = (float)i / STEPS, u = 1 - t, a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t;
			add(a * x0 + b * x1 + c * x2 + d * x3, a * y0 + b * y1 + c * y2 + d * y3);
		}
	}

	// M, L und C, auch mit Kleinbuchstaben (relativ); mehr kommt in Bewegungskurven nicht vor
	private void parse(String path) {
		String[] words = path.replaceAll("([A-Za-z])", " $1 ").replaceAll("(?<=[0-9.])-", " -").replace(',', ' ').trim().split("\\s+");
		char command = 'M';
		for (int i = 0; i < words.length;) {
			if (Character.isLetter(words[i].charAt(0)))
				command = words[i++].charAt(0);
			char kind = Character.toUpperCase(command);
			int count = kind == 'C' ? 6 : 2;
			if (kind != 'C' && kind != 'L' && kind != 'M' || i + count > words.length)
				break;
			float[] v = new float[count];
			for (int k = 0; k < count; k++)
				v[k] = Float.parseFloat(words[i++]) + (Character.isLowerCase(command) && n > 0 ? k % 2 == 0 ? xs[n - 1] : ys[n - 1] : 0);
			if (kind == 'C' && n > 0)
				curve(v[0], v[1], v[2], v[3], v[4], v[5]);
			else
				add(v[count - 2], v[count - 1]);
		}
		if (n == 0) {
			add(0, 0);
			add(1, 1);
		}
	}

	@Override
	public float getInterpolation(float t) {
		if (t <= 0)
			return 0;
		if (t >= 1)
			return 1;
		int low = 0, high = n - 1;
		while (high - low > 1) {
			int middle = (low + high) / 2;
			if (t < xs[middle])
				high = middle;
			else
				low = middle;
		}
		float width = xs[high] - xs[low];
		return width <= 0 ? ys[high] : ys[low] + (t - xs[low]) / width * (ys[high] - ys[low]);
	}
}
