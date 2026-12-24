package android.preference;

import android.content.Context;
import android.util.AttributeSet;
import android.widget.CompoundButton;

public class CheckBoxPreference extends TwoStatePreference {
	public CheckBoxPreference(Context context) {
		super(context);
	}

	public CheckBoxPreference(Context context, AttributeSet attrs) {
		super(context, attrs);
	}

	public CheckBoxPreference(Context context, AttributeSet attrs, int defStyleAttr) {
		super(context, attrs, defStyleAttr);
	}

	public CheckBoxPreference(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
		super(context, attrs, defStyleAttr, defStyleRes);
	}

	@Override
	CompoundButton createBox() {
		return new android.widget.CheckBox(getContext());
	}
}
