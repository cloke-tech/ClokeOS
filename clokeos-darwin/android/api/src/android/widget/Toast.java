// ClokeOS: ersetzt ATLs Toast (dort eine Benachrichtigung). Der Hinweis erscheint unten im Fenster der App.
package android.widget;

import android.app.Activity;
import android.content.Context;
import android.content.ContextWrapper;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;

public class Toast {
	public static final int LENGTH_SHORT = 0, LENGTH_LONG = 1;

	private final Context context;
	private View view;
	private int duration, gravity = Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL, x, y;
	private ViewGroup shownIn;

	public Toast(Context context) {
		this.context = context;
		y = dp(48);
	}

	private int dp(int v) {
		return (int)(v * context.getResources().getDisplayMetrics().density + .5f);
	}

	public static Toast makeText(Context context, int res, int duration) {
		return makeText(context, context.getText(res), duration);
	}

	public static Toast makeText(Context context, CharSequence text, int duration) {
		Toast toast = new Toast(context);
		toast.duration = duration;
		TextView t = new TextView(context);
		t.setId(android.R.id.message);
		t.setText(text);
		t.setTextSize(14);
		t.setTextColor(0xffffffff);
		t.setPadding(toast.dp(16), toast.dp(10), toast.dp(16), toast.dp(10));
		GradientDrawable back = new GradientDrawable();
		back.setColor(0xe6303030);
		back.setCornerRadius(toast.dp(18));
		t.setBackgroundDrawable(back);
		toast.view = t;
		return toast;
	}

	private Activity activity() {
		for (Context c = context; c != null; c = c instanceof ContextWrapper ? ((ContextWrapper)c).getBaseContext() : null)
			if (c instanceof Activity)
				return (Activity)c;
		return Activity.clokeosCurrent;
	}

	public void show() {
		new Handler(Looper.getMainLooper()).post(new Runnable() {
			@Override
			public void run() {
				Activity a = activity();
				if (a == null || view == null || a.getWindow() == null)
					return;
				cancel();
				shownIn = (ViewGroup)a.getWindow().getDecorView();
				FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
				lp.gravity = gravity;
				boolean top = (gravity & Gravity.VERTICAL_GRAVITY_MASK) == Gravity.TOP;
				lp.setMargins(dp(16) + Math.max(x, 0), top ? y : 0, dp(16), top ? 0 : y);
				shownIn.addView(view, lp);
				view.postDelayed(new Runnable() {
					@Override
					public void run() {
						cancel();
					}
				}, duration == LENGTH_LONG ? 3500 : 2000);
			}
		});
	}

	public void cancel() {
		if (shownIn != null && view != null)
			shownIn.removeView(view);
		shownIn = null;
	}

	public void setText(CharSequence s) {
		View t = view instanceof TextView ? view : view != null ? view.findViewById(android.R.id.message) : null;
		if (t instanceof TextView)
			((TextView)t).setText(s);
	}

	public void setText(int res) {
		setText(context.getText(res));
	}

	public void setView(View view) {
		this.view = view;
	}

	public View getView() {
		return view;
	}

	public void setDuration(int duration) {
		this.duration = duration;
	}

	public int getDuration() {
		return duration;
	}

	public void setGravity(int gravity, int x, int y) {
		this.gravity = gravity;
		this.x = x;
		this.y = y;
	}

	public void setMargin(float horizontal, float vertical) {}

	public int getGravity() {
		return gravity;
	}

	public int getXOffset() {
		return x;
	}

	public int getYOffset() {
		return y;
	}
}
