package android.preference;

import android.app.ListActivity;

public class PreferenceActivity extends ListActivity implements PreferenceManager.TreeClick {
	private PreferenceManager manager;

	public PreferenceManager getPreferenceManager() {
		if (manager == null) {
			manager = new PreferenceManager(this);
			manager.click = this;
		}
		return manager;
	}

	public void addPreferencesFromResource(int res) {
		setPreferenceScreen(getPreferenceManager().inflateFromResource(this, res, getPreferenceScreen()));
	}

	public void setPreferenceScreen(PreferenceScreen screen) {
		getPreferenceManager().setPreferenceScreen(screen);
		setContentView(screen.createPage());
	}

	public PreferenceScreen getPreferenceScreen() {
		return getPreferenceManager().getPreferenceScreen();
	}

	public Preference findPreference(CharSequence key) {
		return getPreferenceManager().findPreference(key);
	}

	@Override
	public boolean onPreferenceTreeClick(PreferenceScreen screen, Preference preference) {
		return false;
	}

	protected boolean isValidFragment(String name) {
		return true;
	}
}
