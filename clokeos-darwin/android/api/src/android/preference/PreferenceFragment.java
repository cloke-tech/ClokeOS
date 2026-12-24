package android.preference;

import android.app.Fragment;
import android.content.Intent;
import android.os.Bundle;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;

public abstract class PreferenceFragment extends Fragment implements PreferenceManager.TreeClick {
	public interface OnPreferenceStartFragmentCallback {
		boolean onPreferenceStartFragment(PreferenceFragment caller, Preference preference);
	}

	private PreferenceManager manager;
	private FrameLayout page;

	@Override
	public void onCreate(Bundle state) {
		super.onCreate(state);
		getPreferenceManager();
	}

	public PreferenceManager getPreferenceManager() {
		if (manager == null) {
			manager = new PreferenceManager(getActivity());
			manager.click = this;
		}
		return manager;
	}

	public void addPreferencesFromResource(int res) {
		setPreferenceScreen(getPreferenceManager().inflateFromResource(getActivity(), res, getPreferenceScreen()));
	}

	public void setPreferenceScreen(PreferenceScreen screen) {
		getPreferenceManager().setPreferenceScreen(screen);
		showPage();
	}

	public PreferenceScreen getPreferenceScreen() {
		return getPreferenceManager().getPreferenceScreen();
	}

	public Preference findPreference(CharSequence key) {
		return getPreferenceManager().findPreference(key);
	}

	@Override
	public View onCreateView(LayoutInflater inflater, ViewGroup container, Bundle state) {
		page = new FrameLayout(getActivity());
		showPage();
		return page;
	}

	private void showPage() {
		if (page == null || getPreferenceScreen() == null)
			return;
		page.removeAllViews();
		page.addView(getPreferenceScreen().createPage(), new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
	}

	@Override
	public boolean onPreferenceTreeClick(PreferenceScreen screen, Preference p) {
		if (p.getFragment() == null)
			return false;
		if (getActivity() instanceof OnPreferenceStartFragmentCallback)
			return ((OnPreferenceStartFragmentCallback)getActivity()).onPreferenceStartFragment(this, p);
		getFragmentManager().beginTransaction().replace(getId(), Fragment.instantiate(getActivity(), p.getFragment(), p.peekExtras())).addToBackStack(null).commit();
		return true;
	}

	public void addPreferencesFromIntent(Intent intent) {}
}
