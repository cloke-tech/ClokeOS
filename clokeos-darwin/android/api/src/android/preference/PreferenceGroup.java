package android.preference;

import android.content.Context;
import android.util.AttributeSet;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import java.util.ArrayList;
import java.util.List;

public abstract class PreferenceGroup extends Preference {
	private final List<Preference> children = new ArrayList<>();

	public PreferenceGroup(Context context, AttributeSet attrs) {
		super(context, attrs);
	}

	public PreferenceGroup(Context context, AttributeSet attrs, int defStyleAttr) {
		super(context, attrs, defStyleAttr);
	}

	public PreferenceGroup(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
		super(context, attrs, defStyleAttr, defStyleRes);
	}

	public boolean addPreference(Preference p) {
		if (children.contains(p))
			return true;
		int at = children.size();
		while (at > 0 && children.get(at - 1).compareTo(p) > 0)
			at--;
		children.add(at, p);
		p.parent = this;
		if (manager != null)
			attach(p);
		notifyHierarchyChanged();
		return true;
	}

	private void attach(Preference p) {
		p.onAttachedToHierarchy(manager);
		p.onAttachedToActivity();
	}

	@Override
	protected void onAttachedToHierarchy(PreferenceManager manager) {
		super.onAttachedToHierarchy(manager);
		for (Preference p : new ArrayList<>(children))
			attach(p);
	}

	/** Nach dem Einlesen: abhängige Einträge auf den Stand ihrer Vorgabe bringen */
	void initDependencies(PreferenceGroup root) {
		for (Preference p : children) {
			Preference d = p.getDependency() != null ? root.findPreference(p.getDependency()) : null;
			if (d != null)
				p.setDependencyMet(!d.shouldDisableDependents());
			if (p instanceof PreferenceGroup)
				((PreferenceGroup)p).initDependencies(root);
		}
	}

	void dependencyChanged(String key, boolean disable) {
		for (Preference p : children) {
			if (key.equals(p.getDependency()))
				p.setDependencyMet(!disable);
			if (p instanceof PreferenceGroup)
				((PreferenceGroup)p).dependencyChanged(key, disable);
		}
	}

	public boolean removePreference(Preference p) {
		boolean had = children.remove(p);
		if (had) {
			p.parent = null;
			notifyHierarchyChanged();
		}
		return had;
	}

	public void removeAll() {
		children.clear();
		notifyHierarchyChanged();
	}

	@Override
	protected void notifyHierarchyChanged() {
		if (parent != null)
			parent.notifyHierarchyChanged();
	}

	public Preference findPreference(CharSequence key) {
		if (key != null && key.toString().equals(getKey()))
			return this;
		for (Preference p : children) {
			if (p.getKey() != null && p.getKey().contentEquals(key))
				return p;
			Preference found = p instanceof PreferenceGroup ? ((PreferenceGroup)p).findPreference(key) : null;
			if (found != null)
				return found;
		}
		return null;
	}

	public int getPreferenceCount() {
		return children.size();
	}

	public Preference getPreference(int index) {
		return children.get(index);
	}

	public void setOrderingAsAdded(boolean on) {}

	public boolean isOrderingAsAdded() {
		return true;
	}

	/** Zeilen aller Einträge anhängen; ein Untermenü (PreferenceScreen) erscheint als eine Zeile */
	void addRows(LinearLayout to) {
		for (Preference p : children) {
			to.addView(p.getView(null, to), new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
			if (p instanceof PreferenceGroup && !(p instanceof PreferenceScreen))
				((PreferenceGroup)p).addRows(to);
		}
	}
}
