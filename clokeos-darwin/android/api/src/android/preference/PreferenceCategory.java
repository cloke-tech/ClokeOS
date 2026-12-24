package android.preference;

import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;

public class PreferenceCategory extends PreferenceGroup {
	public PreferenceCategory(Context context) {
		this(context, null);
	}

	public PreferenceCategory(Context context, AttributeSet attrs) {
		super(context, attrs);
	}

	public PreferenceCategory(Context context, AttributeSet attrs, int defStyleAttr) {
		super(context, attrs, defStyleAttr);
	}

	@Override
	protected View onCreateView(ViewGroup parent) {
		TextView t = new TextView(getContext());
		t.setId(android.R.id.title);
		t.setTextSize(13);
		t.setTextColor(color(0x01010435, 0xff00796b)); // colorAccent
		t.setPadding(dp(16), dp(20), dp(16), dp(4));
		return t;
	}

	@Override
	void performClick() {}
}
