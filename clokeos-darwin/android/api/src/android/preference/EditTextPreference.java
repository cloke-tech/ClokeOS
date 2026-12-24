package android.preference;

import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.widget.EditText;

public class EditTextPreference extends DialogPreference {
	private final EditText field;
	private String text;

	public EditTextPreference(Context context) {
		this(context, null);
	}

	public EditTextPreference(Context context, AttributeSet attrs) {
		this(context, attrs, 0);
	}

	public EditTextPreference(Context context, AttributeSet attrs, int defStyleAttr) {
		super(context, attrs, defStyleAttr);
		field = new EditText(context, attrs);
		field.setId(android.R.id.edit);
	}

	@Override
	protected View onCreateDialogView() {
		field.setText(text);
		return field;
	}

	@Override
	protected void onDialogClosed(boolean ok) {
		String s = field.getText().toString();
		if (ok && callChangeListener(s))
			setText(s);
	}

	public void setText(String s) {
		text = s;
		persistString(s);
		notifyChanged();
	}

	public String getText() {
		return text;
	}

	public EditText getEditText() {
		return field;
	}

	@Override
	protected void onSetInitialValue(boolean restore, Object value) {
		text = restore ? getPersistedString(text) : (String)value;
		if (!restore)
			persistString(text);
	}
}
