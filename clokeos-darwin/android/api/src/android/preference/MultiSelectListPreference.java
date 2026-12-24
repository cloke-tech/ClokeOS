package android.preference;

import android.R;
import android.app.AlertDialog;
import android.content.Context;
import android.content.DialogInterface;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import java.util.HashSet;
import java.util.Set;

public class MultiSelectListPreference extends DialogPreference {
	private CharSequence[] entries, values;
	private Set<String> chosen = new HashSet<>();
	private Set<String> pending;

	public MultiSelectListPreference(Context context) {
		this(context, null);
	}

	public MultiSelectListPreference(Context context, AttributeSet attrs) {
		super(context, attrs);
		if (attrs == null)
			return;
		TypedArray a = context.obtainStyledAttributes(attrs, R.styleable.ListPreference, 0, 0); // gleiche Attribute
		entries = a.getTextArray(R.styleable.ListPreference_entries);
		values = a.getTextArray(R.styleable.ListPreference_entryValues);
		a.recycle();
	}

	@Override
	protected void onPrepareDialogBuilder(AlertDialog.Builder builder) {
		pending = new HashSet<>(chosen);
		boolean[] on = new boolean[values.length];
		for (int i = 0; i < on.length; i++)
			on[i] = chosen.contains(values[i].toString());
		builder.setMultiChoiceItems(entries, on, new DialogInterface.OnMultiChoiceClickListener() {
			@Override
			public void onClick(DialogInterface d, int which, boolean checked) {
				if (checked)
					pending.add(values[which].toString());
				else
					pending.remove(values[which].toString());
			}
		});
	}

	@Override
	protected void onDialogClosed(boolean ok) {
		if (ok && callChangeListener(pending))
			setValues(pending);
	}

	public void setValues(Set<String> v) {
		chosen = new HashSet<>(v);
		persistStringSet(chosen);
	}

	public Set<String> getValues() {
		return chosen;
	}

	public void setEntries(CharSequence[] e) {
		entries = e;
	}

	public CharSequence[] getEntries() {
		return entries;
	}

	public void setEntryValues(CharSequence[] v) {
		values = v;
	}

	public CharSequence[] getEntryValues() {
		return values;
	}

	@Override
	protected Object onGetDefaultValue(TypedArray a, int index) {
		Set<String> s = new HashSet<>();
		CharSequence[] t = a.getTextArray(index);
		for (int i = 0; t != null && i < t.length; i++)
			s.add(t[i].toString());
		return s;
	}

	@Override
	@SuppressWarnings("unchecked")
	protected void onSetInitialValue(boolean restore, Object v) {
		chosen = restore ? new HashSet<>(getPersistedStringSet(chosen)) : (Set<String>)v;
		if (!restore)
			persistStringSet(chosen);
	}
}
