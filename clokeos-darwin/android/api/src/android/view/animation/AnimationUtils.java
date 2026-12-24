// ClokeOS: ATLs Fassung liefert bei loadInterpolator null; damit bricht jede Fortschrittsanzeige im Material-Design ab
package android.view.animation;

import android.content.Context;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.content.res.XmlResourceParser;
import android.util.AttributeSet;
import android.util.Xml;
import com.android.internal.R;
import java.io.IOException;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

public class AnimationUtils {
	public static Animation loadAnimation(Context context, int id) {
		return new Animation();
	}

	public static long currentAnimationTimeMillis() {
		return System.currentTimeMillis();
	}

	public static Interpolator loadInterpolator(Context context, int id) {
		if (id != 0) {
			try (XmlResourceParser parser = context.getResources().getXml(id)) {
				int type;
				while ((type = parser.next()) != XmlPullParser.START_TAG && type != XmlPullParser.END_DOCUMENT) {}
				if (type == XmlPullParser.START_TAG)
					return create(context, parser.getName(), Xml.asAttributeSet(parser));
			} catch (XmlPullParserException | IOException | Resources.NotFoundException e) {
				e.printStackTrace();
			}
		}
		return new LinearInterpolator();
	}

	private static Interpolator create(Context context, String name, AttributeSet attrs) {
		switch (name) {
			case "accelerateInterpolator":
				return new AccelerateInterpolator(value(context, attrs, R.styleable.AccelerateInterpolator, R.styleable.AccelerateInterpolator_factor, 1));
			case "decelerateInterpolator":
				return new DecelerateInterpolator(value(context, attrs, R.styleable.DecelerateInterpolator, R.styleable.DecelerateInterpolator_factor, 1));
			case "accelerateDecelerateInterpolator":
				return new AccelerateDecelerateInterpolator();
			case "overshootInterpolator":
				return new OvershootInterpolator(value(context, attrs, R.styleable.OvershootInterpolator, R.styleable.OvershootInterpolator_tension, 2));
			case "pathInterpolator":
				return new PathInterpolator(context, attrs);
			default:
				return new LinearInterpolator();
		}
	}

	private static float value(Context context, AttributeSet attrs, int[] styleable, int index, float otherwise) {
		TypedArray a = context.obtainStyledAttributes(attrs, styleable);
		float v = a.getFloat(index, otherwise);
		a.recycle();
		return v;
	}
}
