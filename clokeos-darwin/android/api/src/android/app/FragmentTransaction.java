// ClokeOS: ersetzt ATLs FragmentTransaction (dort nur add ohne Behälter)
package android.app;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import java.util.ArrayList;
import java.util.List;

public class FragmentTransaction {
	public static final int TRANSIT_NONE = 0, TRANSIT_FRAGMENT_OPEN = 4097, TRANSIT_FRAGMENT_CLOSE = 8194, TRANSIT_FRAGMENT_FADE = 4099;
	private static final int ADD = 1, REMOVE = 2, HIDE = 3, SHOW = 4;

	private static class Op {
		final int kind;
		final Fragment fragment;

		Op(int kind, Fragment fragment) {
			this.kind = kind;
			this.fragment = fragment;
		}
	}

	private final Activity activity;
	private final List<Op> ops = new ArrayList<>(), done = new ArrayList<>();
	private boolean back;
	String name;

	public FragmentTransaction(Activity activity) {
		this.activity = activity;
	}

	// Ohne Behälter: sofort eintragen, der Lebenslauf folgt der Activity (so verlässt sich androidx auf ATL)
	public FragmentTransaction add(Fragment fragment, String tag) {
		fragment.activity = activity;
		fragment.tag = tag;
		fragment.state = activity.fragmentState;
		activity.fragments.add(fragment);
		return this;
	}

	public FragmentTransaction add(int container, Fragment fragment) {
		return add(container, fragment, null);
	}

	public FragmentTransaction add(int container, Fragment fragment, String tag) {
		if (container == 0)
			return add(fragment, tag);
		fragment.containerId = container;
		fragment.tag = tag;
		ops.add(new Op(ADD, fragment));
		return this;
	}

	public FragmentTransaction replace(int container, Fragment fragment) {
		return replace(container, fragment, null);
	}

	public FragmentTransaction replace(int container, Fragment fragment, String tag) {
		fragment.containerId = container;
		fragment.tag = tag;
		ops.add(new Op(REMOVE, null));
		ops.add(new Op(ADD, fragment));
		return this;
	}

	public FragmentTransaction remove(Fragment fragment) {
		ops.add(new Op(REMOVE, fragment));
		return this;
	}

	public FragmentTransaction hide(Fragment fragment) {
		ops.add(new Op(HIDE, fragment));
		return this;
	}

	public FragmentTransaction show(Fragment fragment) {
		ops.add(new Op(SHOW, fragment));
		return this;
	}

	public FragmentTransaction attach(Fragment fragment) {
		ops.add(new Op(ADD, fragment));
		return this;
	}

	public FragmentTransaction detach(Fragment fragment) {
		return remove(fragment);
	}

	public FragmentTransaction addToBackStack(String name) {
		back = true;
		this.name = name;
		return this;
	}

	public FragmentTransaction disallowAddToBackStack() {
		return this;
	}

	public boolean isAddToBackStackAllowed() {
		return true;
	}

	public boolean isEmpty() {
		return ops.isEmpty();
	}

	public FragmentTransaction setCustomAnimations(int enter, int exit) {
		return this;
	}

	public FragmentTransaction setCustomAnimations(int enter, int exit, int popEnter, int popExit) {
		return this;
	}

	public FragmentTransaction setTransition(int transit) {
		return this;
	}

	public FragmentTransaction setTransitionStyle(int res) {
		return this;
	}

	public FragmentTransaction setBreadCrumbTitle(CharSequence title) {
		return this;
	}

	public FragmentTransaction setReorderingAllowed(boolean allowed) {
		return this;
	}

	public int commit() {
		if (ops.isEmpty())
			return 0;
		activity.pendingTransactions.add(this);
		final Activity a = activity;
		new Handler(Looper.getMainLooper()).post(new Runnable() {
			@Override
			public void run() {
				a.getFragmentManager().executePendingTransactions();
			}
		});
		return 0;
	}

	public int commitAllowingStateLoss() {
		return commit();
	}

	public void commitNow() {
		run();
	}

	public void commitNowAllowingStateLoss() {
		run();
	}

	void run() {
		for (Op op : ops) {
			if (op.kind == REMOVE && op.fragment == null) { // replace: alles, was im selben Behälter liegt
				int container = ops.get(ops.indexOf(op) + 1).fragment.containerId;
				for (Fragment f : new ArrayList<>(activity.fragments))
					if (f.containerId == container)
						apply(new Op(REMOVE, f));
			} else {
				apply(op);
			}
		}
		if (back)
			activity.backStack.add(this);
		activity.invalidateOptionsMenu();
	}

	void undo() {
		for (int i = done.size() - 1; i >= 0; i--) {
			Op op = done.get(i);
			apply(new Op(op.kind == ADD ? REMOVE : op.kind == REMOVE ? ADD : op.kind == HIDE ? SHOW : HIDE, op.fragment));
		}
		activity.invalidateOptionsMenu();
	}

	private void apply(Op op) {
		Fragment f = op.fragment;
		done.add(op);
		switch (op.kind) {
			case ADD:
				if (activity.fragments.contains(f))
					return;
				f.activity = activity;
				activity.fragments.add(f);
				f.onAttach((Context)activity);
				f.moveTo(activity.fragmentState);
				break;
			case REMOVE:
				if (!activity.fragments.remove(f))
					return;
				f.moveTo(Fragment.NEW);
				break;
			default:
				f.hidden = op.kind == HIDE;
				if (f.view != null)
					f.view.setVisibility(f.hidden ? View.GONE : View.VISIBLE);
				f.onHiddenChanged(f.hidden);
		}
	}
}
