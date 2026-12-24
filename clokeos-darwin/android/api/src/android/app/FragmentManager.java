// ClokeOS: ersetzt ATLs FragmentManager. Der Zustand liegt in der Activity.
package android.app;

import android.os.Bundle;
import java.util.ArrayList;
import java.util.List;

public class FragmentManager {
	public static final int POP_BACK_STACK_INCLUSIVE = 1;

	public interface OnBackStackChangedListener {
		void onBackStackChanged();
	}

	public interface BackStackEntry {
		int getId();
		String getName();
	}

	private final Activity activity;

	public FragmentManager(Activity activity) {
		this.activity = activity;
	}

	public FragmentTransaction beginTransaction() {
		return new FragmentTransaction(activity);
	}

	public boolean executePendingTransactions() {
		if (activity.pendingTransactions.isEmpty())
			return false;
		List<FragmentTransaction> list = new ArrayList<>(activity.pendingTransactions);
		activity.pendingTransactions.clear();
		if (activity.destroyed)
			return false;
		for (FragmentTransaction t : list)
			t.run();
		return true;
	}

	public Fragment findFragmentByTag(String tag) {
		for (int i = activity.fragments.size() - 1; tag != null && i >= 0; i--)
			if (tag.equals(activity.fragments.get(i).tag))
				return activity.fragments.get(i);
		return null;
	}

	public Fragment findFragmentById(int id) {
		for (int i = activity.fragments.size() - 1; i >= 0; i--)
			if (activity.fragments.get(i).containerId == id)
				return activity.fragments.get(i);
		return null;
	}

	public List<Fragment> getFragments() {
		return new ArrayList<>(activity.fragments);
	}

	public int getBackStackEntryCount() {
		return activity.backStack.size();
	}

	public BackStackEntry getBackStackEntryAt(final int index) {
		return new BackStackEntry() {
			@Override
			public int getId() {
				return index;
			}
			@Override
			public String getName() {
				return activity.backStack.get(index).name;
			}
		};
	}

	public void popBackStack() {
		popBackStackImmediate();
	}

	public void popBackStack(String name, int flags) {
		popBackStackImmediate(name, flags);
	}

	public void popBackStack(int id, int flags) {
		while (activity.backStack.size() > id + ((flags & POP_BACK_STACK_INCLUSIVE) != 0 ? 0 : 1))
			popBackStackImmediate();
	}

	public boolean popBackStackImmediate() {
		executePendingTransactions();
		if (activity.backStack.isEmpty())
			return false;
		activity.backStack.remove(activity.backStack.size() - 1).undo();
		return true;
	}

	public boolean popBackStackImmediate(String name, int flags) {
		if (name == null) {
			boolean any = false;
			while ((flags & POP_BACK_STACK_INCLUSIVE) != 0 && popBackStackImmediate())
				any = true;
			return any || popBackStackImmediate();
		}
		int at = activity.backStack.size() - 1;
		while (at >= 0 && !name.equals(activity.backStack.get(at).name))
			at--;
		if (at < 0)
			return false;
		popBackStack(at, flags);
		return true;
	}

	public void addOnBackStackChangedListener(OnBackStackChangedListener l) {}
	public void removeOnBackStackChangedListener(OnBackStackChangedListener l) {}

	public boolean isDestroyed() {
		return activity.destroyed;
	}

	public boolean isStateSaved() {
		return false;
	}

	public void putFragment(Bundle bundle, String key, Fragment fragment) {}

	public Fragment getFragment(Bundle bundle, String key) {
		return null;
	}

	public void invalidateOptionsMenu() {
		activity.invalidateOptionsMenu();
	}
}
