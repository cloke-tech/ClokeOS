// ClokeOS: Einstellungsseiten (android.preference) für ATL, das nur leere Hüllen hat
package android.preference;

import android.R;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.TypedArray;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.util.AttributeSet;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.Set;

public class Preference implements Comparable<Preference> {
	public static final int DEFAULT_ORDER = Integer.MAX_VALUE;

	public interface OnPreferenceChangeListener {
		boolean onPreferenceChange(Preference preference, Object newValue);
	}

	public interface OnPreferenceClickListener {
		boolean onPreferenceClick(Preference preference);
	}

	private final Context context;
	PreferenceManager manager;
	PreferenceGroup parent;
	private CharSequence title, summary;
	private Drawable icon;
	private String key, dependency, fragment;
	private boolean enabled = true, persistent = true, selectable = true, dependencyMet = true;
	private int order = DEFAULT_ORDER, layout, widgetLayout;
	private Object defaultValue;
	private Intent intent;
	private Bundle extras;
	private OnPreferenceChangeListener change;
	private OnPreferenceClickListener click;
	private View view;

	public Preference(Context context) {
		this(context, null);
	}

	public Preference(Context context, AttributeSet attrs) {
		this(context, attrs, 0);
	}

	public Preference(Context context, AttributeSet attrs, int defStyleAttr) {
		this(context, attrs, defStyleAttr, 0);
	}

	public Preference(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
		this.context = context;
		if (attrs == null)
			return;
		TypedArray a = context.obtainStyledAttributes(attrs, R.styleable.Preference, 0, 0);
		title = a.getText(R.styleable.Preference_title);
		summary = a.getText(R.styleable.Preference_summary);
		key = a.getString(R.styleable.Preference_key);
		dependency = a.getString(R.styleable.Preference_dependency);
		fragment = a.getString(R.styleable.Preference_fragment);
		enabled = a.getBoolean(R.styleable.Preference_enabled, true);
		persistent = a.getBoolean(R.styleable.Preference_persistent, true);
		selectable = a.getBoolean(R.styleable.Preference_selectable, true);
		order = a.getInt(R.styleable.Preference_order, DEFAULT_ORDER);
		layout = a.getResourceId(R.styleable.Preference_layout, 0);
		widgetLayout = a.getResourceId(R.styleable.Preference_widgetLayout, 0);
		if (a.hasValue(R.styleable.Preference_icon))
			icon = a.getDrawable(R.styleable.Preference_icon);
		if (a.hasValue(R.styleable.Preference_defaultValue))
			defaultValue = onGetDefaultValue(a, R.styleable.Preference_defaultValue);
		a.recycle();
	}

	protected Object onGetDefaultValue(TypedArray a, int index) {
		return a.getString(index);
	}

	protected void onSetInitialValue(boolean restore, Object value) {}

	protected void onAttachedToHierarchy(PreferenceManager manager) {
		this.manager = manager;
		if (shouldPersist() && getSharedPreferences().contains(key))
			onSetInitialValue(true, null);
		else if (defaultValue != null)
			onSetInitialValue(false, defaultValue);
	}

	protected void onAttachedToActivity() {}
	protected void onPrepareForRemoval() {}

	// Zeile
	int dp(int v) {
		return (int)(v * context.getResources().getDisplayMetrics().density + .5f);
	}

	int color(int attr, int fallback) {
		TypedArray a = context.obtainStyledAttributes(new int[] {attr});
		int c = a.getColor(0, fallback);
		a.recycle();
		return c;
	}

	private TextView text(int id, int sp) {
		TextView t = new TextView(context);
		t.setId(id);
		t.setTextSize(sp);
		t.setTextColor(color(R.attr.textColorPrimary, 0xff202020));
		return t;
	}

	protected View onCreateView(ViewGroup parent) {
		if (layout != 0)
			return LayoutInflater.from(context).inflate(layout, parent, false);
		LinearLayout row = new LinearLayout(context);
		row.setGravity(Gravity.CENTER_VERTICAL);
		row.setMinimumHeight(dp(56));
		row.setPadding(dp(16), dp(8), dp(16), dp(8));
		ImageView image = new ImageView(context);
		image.setId(R.id.icon);
		LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(dp(24), dp(24));
		lp.setMargins(0, 0, dp(16), 0);
		row.addView(image, lp);
		LinearLayout texts = new LinearLayout(context);
		texts.setOrientation(LinearLayout.VERTICAL);
		int wrap = ViewGroup.LayoutParams.WRAP_CONTENT, match = ViewGroup.LayoutParams.MATCH_PARENT;
		texts.addView(text(R.id.title, 16), new LinearLayout.LayoutParams(match, wrap));
		texts.addView(text(R.id.summary, 13), new LinearLayout.LayoutParams(match, wrap));
		row.addView(texts, new LinearLayout.LayoutParams(0, wrap, 1));
		View widget = widgetLayout != 0 ? LayoutInflater.from(context).inflate(widgetLayout, row, false) : onCreateWidget();
		if (widget != null)
			row.addView(widget, new LinearLayout.LayoutParams(wrap, wrap));
		return row;
	}

	View onCreateWidget() {
		return null;
	}

	protected void onBindView(View view) {
		View t = view.findViewById(R.id.title), s = view.findViewById(R.id.summary), i = view.findViewById(R.id.icon);
		CharSequence text = getSummary();
		if (t instanceof TextView)
			((TextView)t).setText(title == null ? "" : title);
		if (s instanceof TextView) {
			((TextView)s).setText(text == null ? "" : text);
			s.setAlpha(.7f);
			s.setVisibility(text == null || text.length() == 0 ? View.GONE : View.VISIBLE);
		}
		if (i instanceof ImageView) {
			((ImageView)i).setImageDrawable(icon);
			i.setVisibility(icon == null ? View.GONE : View.VISIBLE);
		}
		view.setAlpha(isEnabled() ? 1f : .4f);
	}

	public View getView(View old, ViewGroup parent) {
		view = onCreateView(parent);
		onBindView(view);
		view.setOnClickListener(new View.OnClickListener() {
			@Override
			public void onClick(View v) {
				performClick();
			}
		});
		return view;
	}

	void performClick() {
		if (!isEnabled() || !selectable)
			return;
		onClick();
		if (click != null && click.onPreferenceClick(this))
			return;
		if (manager != null && manager.treeClick(this))
			return;
		if (intent != null)
			context.startActivity(intent);
	}

	protected void onClick() {}

	protected void notifyChanged() {
		if (view != null)
			onBindView(view);
	}

	protected void notifyHierarchyChanged() {}

	// Abhängigkeiten
	public boolean shouldDisableDependents() {
		return !isEnabled();
	}

	public void notifyDependencyChange(boolean disable) {
		PreferenceGroup root = parent;
		while (root != null && root.parent != null)
			root = root.parent;
		if (root != null && key != null)
			root.dependencyChanged(key, disable);
	}

	void setDependencyMet(boolean met) {
		if (dependencyMet == met)
			return;
		dependencyMet = met;
		notifyChanged();
		notifyDependencyChange(shouldDisableDependents());
	}

	public void setDependency(String key) {
		dependency = key;
	}

	public String getDependency() {
		return dependency;
	}

	// Werte
	protected boolean callChangeListener(Object value) {
		return change == null || change.onPreferenceChange(this, value);
	}

	protected boolean shouldPersist() {
		return manager != null && persistent && hasKey();
	}

	public SharedPreferences getSharedPreferences() {
		return manager != null ? manager.getSharedPreferences() : null;
	}

	public SharedPreferences.Editor getEditor() {
		return manager != null ? getSharedPreferences().edit() : null;
	}

	protected boolean persistString(String v) {
		if (!shouldPersist())
			return false;
		getEditor().putString(key, v).apply();
		return true;
	}

	protected String getPersistedString(String def) {
		return shouldPersist() ? getSharedPreferences().getString(key, def) : def;
	}

	public boolean persistStringSet(Set<String> v) {
		if (!shouldPersist())
			return false;
		getEditor().putStringSet(key, v).apply();
		return true;
	}

	public Set<String> getPersistedStringSet(Set<String> def) {
		return shouldPersist() ? getSharedPreferences().getStringSet(key, def) : def;
	}

	protected boolean persistInt(int v) {
		if (!shouldPersist())
			return false;
		getEditor().putInt(key, v).apply();
		return true;
	}

	protected int getPersistedInt(int def) {
		return shouldPersist() ? getSharedPreferences().getInt(key, def) : def;
	}

	protected boolean persistLong(long v) {
		if (!shouldPersist())
			return false;
		getEditor().putLong(key, v).apply();
		return true;
	}

	protected long getPersistedLong(long def) {
		return shouldPersist() ? getSharedPreferences().getLong(key, def) : def;
	}

	protected boolean persistFloat(float v) {
		if (!shouldPersist())
			return false;
		getEditor().putFloat(key, v).apply();
		return true;
	}

	protected float getPersistedFloat(float def) {
		return shouldPersist() ? getSharedPreferences().getFloat(key, def) : def;
	}

	protected boolean persistBoolean(boolean v) {
		if (!shouldPersist())
			return false;
		getEditor().putBoolean(key, v).apply();
		return true;
	}

	protected boolean getPersistedBoolean(boolean def) {
		return shouldPersist() ? getSharedPreferences().getBoolean(key, def) : def;
	}

	// Eigenschaften
	public Context getContext() {
		return context;
	}

	public PreferenceManager getPreferenceManager() {
		return manager;
	}

	public PreferenceGroup getParent() {
		return parent;
	}

	public void setTitle(CharSequence s) {
		title = s;
		notifyChanged();
	}

	public void setTitle(int res) {
		setTitle(context.getText(res));
	}

	public CharSequence getTitle() {
		return title;
	}

	public void setSummary(CharSequence s) {
		summary = s;
		notifyChanged();
	}

	public void setSummary(int res) {
		setSummary(context.getText(res));
	}

	public CharSequence getSummary() {
		return summary;
	}

	public void setIcon(Drawable d) {
		icon = d;
		notifyChanged();
	}

	public void setIcon(int res) {
		setIcon(context.getDrawable(res));
	}

	public Drawable getIcon() {
		return icon;
	}

	public void setKey(String s) {
		key = s;
	}

	public String getKey() {
		return key;
	}

	public boolean hasKey() {
		return key != null && !key.isEmpty();
	}

	public void setEnabled(boolean on) {
		enabled = on;
		notifyChanged();
		notifyDependencyChange(shouldDisableDependents());
	}

	public boolean isEnabled() {
		return enabled && dependencyMet;
	}

	public void setSelectable(boolean on) {
		selectable = on;
	}

	public boolean isSelectable() {
		return selectable;
	}

	public void setShouldDisableView(boolean on) {}

	public void setPersistent(boolean on) {
		persistent = on;
	}

	public boolean isPersistent() {
		return persistent;
	}

	public void setOrder(int order) {
		this.order = order;
	}

	public int getOrder() {
		return order;
	}

	public void setDefaultValue(Object value) {
		defaultValue = value;
	}

	public void setLayoutResource(int res) {
		layout = res;
	}

	public int getLayoutResource() {
		return layout;
	}

	public void setWidgetLayoutResource(int res) {
		widgetLayout = res;
	}

	public int getWidgetLayoutResource() {
		return widgetLayout;
	}

	public void setIntent(Intent intent) {
		this.intent = intent;
	}

	public Intent getIntent() {
		return intent;
	}

	public void setFragment(String name) {
		fragment = name;
	}

	public String getFragment() {
		return fragment;
	}

	public Bundle getExtras() {
		if (extras == null)
			extras = new Bundle();
		return extras;
	}

	public Bundle peekExtras() {
		return extras;
	}

	public void setOnPreferenceChangeListener(OnPreferenceChangeListener l) {
		change = l;
	}

	public OnPreferenceChangeListener getOnPreferenceChangeListener() {
		return change;
	}

	public void setOnPreferenceClickListener(OnPreferenceClickListener l) {
		click = l;
	}

	public OnPreferenceClickListener getOnPreferenceClickListener() {
		return click;
	}

	@Override
	public int compareTo(Preference other) {
		return order != other.order ? Integer.compare(order, other.order) : 0;
	}

	@Override
	public String toString() {
		return title + " " + getSummary();
	}
}
