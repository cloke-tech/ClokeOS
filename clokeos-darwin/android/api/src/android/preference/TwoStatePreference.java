package android.preference;

import android.R;
import android.content.Context;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import android.view.View;
import android.widget.CompoundButton;

public abstract class TwoStatePreference extends Preference {
	private CharSequence on, off;
	private boolean checked, disableWhenOn, busy;
	private CompoundButton box;

	public TwoStatePreference(Context context) {
		this(context, null);
	}

	public TwoStatePreference(Context context, AttributeSet attrs) {
		this(context, attrs, 0);
	}

	public TwoStatePreference(Context context, AttributeSet attrs, int defStyleAttr) {
		this(context, attrs, defStyleAttr, 0);
	}

	public TwoStatePreference(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
		super(context, attrs, defStyleAttr, defStyleRes);
		if (attrs == null)
			return;
		TypedArray a = context.obtainStyledAttributes(attrs, R.styleable.CheckBoxPreference, 0, 0); // SwitchPreference: gleiche Nummern
		on = a.getText(R.styleable.CheckBoxPreference_summaryOn);
		off = a.getText(R.styleable.CheckBoxPreference_summaryOff);
		disableWhenOn = a.getBoolean(R.styleable.CheckBoxPreference_disableDependentsState, false);
		a.recycle();
	}

	abstract CompoundButton createBox();

	@Override
	View onCreateWidget() {
		box = createBox();
		box.setChecked(checked);
		box.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
			@Override
			public void onCheckedChanged(CompoundButton b, boolean now) {
				if (!busy && now != checked)
					performClick();
				sync();
			}
		});
		return box;
	}

	private void sync() {
		if (box == null || busy || box.isChecked() == checked)
			return;
		busy = true;
		box.setChecked(checked);
		busy = false;
	}

	@Override
	protected void onBindView(View view) {
		super.onBindView(view);
		sync();
	}

	@Override
	protected void onClick() {
		boolean now = !checked;
		if (callChangeListener(now))
			setChecked(now);
	}

	public void setChecked(boolean now) {
		if (checked == now)
			return;
		checked = now;
		persistBoolean(now);
		notifyDependencyChange(shouldDisableDependents());
		notifyChanged();
	}

	public boolean isChecked() {
		return checked;
	}

	@Override
	public boolean shouldDisableDependents() {
		return (disableWhenOn ? checked : !checked) || super.shouldDisableDependents();
	}

	@Override
	public CharSequence getSummary() {
		CharSequence s = checked ? on : off;
		return s != null && s.length() > 0 ? s : super.getSummary();
	}

	public void setSummaryOn(CharSequence s) {
		on = s;
		notifyChanged();
	}

	public void setSummaryOn(int res) {
		setSummaryOn(getContext().getText(res));
	}

	public CharSequence getSummaryOn() {
		return on;
	}

	public void setSummaryOff(CharSequence s) {
		off = s;
		notifyChanged();
	}

	public void setSummaryOff(int res) {
		setSummaryOff(getContext().getText(res));
	}

	public CharSequence getSummaryOff() {
		return off;
	}

	public void setDisableDependentsState(boolean state) {
		disableWhenOn = state;
	}

	public boolean getDisableDependentsState() {
		return disableWhenOn;
	}

	@Override
	protected Object onGetDefaultValue(TypedArray a, int index) {
		return a.getBoolean(index, false);
	}

	@Override
	protected void onSetInitialValue(boolean restore, Object value) {
		checked = restore ? getPersistedBoolean(checked) : (Boolean)value;
		if (!restore)
			persistBoolean(checked);
	}
}
