package android.preference;

import android.R;
import android.app.AlertDialog;
import android.content.Context;
import android.content.DialogInterface;
import android.content.res.TypedArray;
import android.util.AttributeSet;

public class ListPreference extends DialogPreference {
	private CharSequence[] entries, values;
	private String value, summary;

	public ListPreference(Context context) {
		this(context, null);
	}

	public ListPreference(Context context, AttributeSet attrs) {
		this(context, attrs, 0);
	}

	public ListPreference(Context context, AttributeSet attrs, int defStyleAttr) {
		super(context, attrs, defStyleAttr);
		CharSequence s = super.getSummary();
		summary = s != null ? s.toString() : null;
		if (attrs == null)
			return;
		TypedArray a = context.obtainStyledAttributes(attrs, R.styleable.ListPreference, 0, 0);
		entries = a.getTextArray(R.styleable.ListPreference_entries);
		values = a.getTextArray(R.styleable.ListPreference_entryValues);
		a.recycle();
	}

	@Override
	protected void onPrepareDialogBuilder(AlertDialog.Builder builder) {
		if (entries == null || values == null)
			return;
		builder.setPositiveButton(null, null);
		builder.setSingleChoiceItems(entries, findIndexOfValue(value), new DialogInterface.OnClickListener() {
			@Override
			public void onClick(DialogInterface d, int which) {
				String v = values[which].toString();
				d.dismiss();
				if (callChangeListener(v))
					setValue(v);
			}
		});
	}

	public void setValue(String v) {
		if (v == null ? value == null : v.equals(value))
			return;
		value = v;
		persistString(v);
		notifyChanged();
	}

	public void setValueIndex(int index) {
		setValue(values[index].toString());
	}

	public String getValue() {
		return value;
	}

	public CharSequence getEntry() {
		int i = findIndexOfValue(value);
		return i >= 0 && entries != null ? entries[i] : null;
	}

	public int findIndexOfValue(String v) {
		for (int i = 0; v != null && values != null && i < values.length; i++)
			if (values[i].toString().equals(v))
				return i;
		return -1;
	}

	@Override
	public CharSequence getSummary() {
		CharSequence e = getEntry();
		return summary == null ? super.getSummary() : summary.contains("%") ? String.format(summary, e == null ? "" : e) : summary;
	}

	@Override
	public void setSummary(CharSequence s) {
		summary = s != null ? s.toString() : null;
		super.setSummary(s);
	}

	public void setEntries(CharSequence[] e) {
		entries = e;
	}

	public void setEntries(int res) {
		entries = getContext().getResources().getTextArray(res);
	}

	public CharSequence[] getEntries() {
		return entries;
	}

	public void setEntryValues(CharSequence[] v) {
		values = v;
	}

	public void setEntryValues(int res) {
		values = getContext().getResources().getTextArray(res);
	}

	public CharSequence[] getEntryValues() {
		return values;
	}

	@Override
	protected void onSetInitialValue(boolean restore, Object v) {
		value = restore ? getPersistedString(value) : (String)v;
		if (!restore)
			persistString(value);
	}
}
