package android.preference;

import android.content.Context;
import android.util.AttributeSet;
import android.widget.CompoundButton;

public class SwitchPreference extends TwoStatePreference {
	public SwitchPreference(Context context) {
		super(context);
	}

	public SwitchPreference(Context context, AttributeSet attrs) {
		super(context, attrs);
	}

	public SwitchPreference(Context context, AttributeSet attrs, int defStyleAttr) {
		super(context, attrs, defStyleAttr);
	}

	public SwitchPreference(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
		super(context, attrs, defStyleAttr, defStyleRes);
	}

	@Override
	CompoundButton createBox() {
		return new android.widget.Switch(getContext());
	}
}
