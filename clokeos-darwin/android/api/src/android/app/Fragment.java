// ClokeOS: ersetzt ATLs Fragment. Mit Ansicht und Lebenslauf; Fragmente ohne Behälter verhalten sich wie bisher in ATL.
package android.app;

import android.content.Context;
import android.content.Intent;
import android.content.res.Resources;
import android.os.Bundle;
import android.view.LayoutInflater;
import android.view.Menu;
import android.view.MenuInflater;
import android.view.MenuItem;
import android.view.View;
import android.view.ViewGroup;

public class Fragment {
	static final int NEW = 0, CREATED = 1, STARTED = 2, RESUMED = 3;

	Activity activity;
	int state = NEW, containerId;
	String tag;
	View view;
	boolean hidden, hasMenu;
	private Bundle arguments;
	private Fragment target;
	private int targetCode;

	public static Fragment instantiate(Context context, String name) {
		return instantiate(context, name, null);
	}

	public static Fragment instantiate(Context context, String name, Bundle args) {
		try {
			Fragment f = (Fragment)context.getClassLoader().loadClass(name).newInstance();
			f.arguments = args;
			return f;
		} catch (ReflectiveOperationException e) {
			throw new RuntimeException("Fragment " + name, e);
		}
	}

	/** Lebenslauf bis zu diesem Zustand vor- oder zurückspulen */
	void moveTo(int to) {
		if (state == NEW && to > NEW) {
			state = CREATED;
			onCreate(null);
			if (containerId != 0) {
				ViewGroup container = (ViewGroup)activity.findViewById(containerId);
				view = onCreateView(activity.getLayoutInflater(), container, null);
				if (view != null) {
					if (view.getParent() == null && container != null)
						container.addView(view);
					view.setVisibility(hidden ? View.GONE : View.VISIBLE);
					onViewCreated(view, null);
				}
				onActivityCreated(null);
				onViewStateRestored(null);
			}
		}
		while (state < to) {
			if (++state == STARTED)
				onStart();
			else
				onResume();
		}
		while (state > to) {
			if (state == RESUMED)
				onPause();
			else if (state == STARTED)
				onStop();
			else {
				if (containerId != 0) {
					onDestroyView();
					if (view != null && view.getParent() instanceof ViewGroup)
						((ViewGroup)view.getParent()).removeView(view);
					view = null;
				}
				onDestroy();
				if (containerId != 0)
					onDetach();
			}
			state--;
		}
	}

	public void onAttach(Context context) {
		if (context instanceof Activity)
			onAttach((Activity)context);
	}

	public void onAttach(Activity activity) {}
	public void onAttachFragment(Fragment child) {}
	public void onCreate(Bundle state) {}

	public View onCreateView(LayoutInflater inflater, ViewGroup container, Bundle state) {
		return null;
	}

	public void onViewCreated(View view, Bundle state) {}
	public void onActivityCreated(Bundle state) {}
	public void onViewStateRestored(Bundle state) {}
	public void onStart() {}
	public void onResume() {}
	public void onPause() {}
	public void onStop() {}
	public void onDestroyView() {}
	public void onDestroy() {}
	public void onDetach() {}
	public void onHiddenChanged(boolean hidden) {}
	public void onSaveInstanceState(Bundle state) {}
	public void onLowMemory() {}
	public void onTrimMemory(int level) {}
	public void onConfigurationChanged(android.content.res.Configuration config) {}
	public void onActivityResult(int request, int result, Intent data) {}
	public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {}
	public void onCreateOptionsMenu(Menu menu, MenuInflater inflater) {}
	public void onPrepareOptionsMenu(Menu menu) {}

	public boolean onOptionsItemSelected(MenuItem item) {
		return false;
	}

	public void setHasOptionsMenu(boolean has) {
		hasMenu = has;
		if (activity != null)
			activity.invalidateOptionsMenu();
	}

	public final Activity getActivity() {
		return activity;
	}

	public Context getContext() {
		return activity;
	}

	public final Object getHost() {
		return activity;
	}

	public final FragmentManager getFragmentManager() {
		return activity != null ? activity.getFragmentManager() : null;
	}

	public final FragmentManager getChildFragmentManager() {
		return getFragmentManager();
	}

	public final LayoutInflater getLayoutInflater() {
		return activity.getLayoutInflater();
	}

	public View getView() {
		return view;
	}

	public final Resources getResources() {
		return activity.getResources();
	}

	public final String getString(int res) {
		return getResources().getString(res);
	}

	public final String getString(int res, Object... args) {
		return getResources().getString(res, args);
	}

	public final CharSequence getText(int res) {
		return getResources().getText(res);
	}

	public void setArguments(Bundle args) {
		arguments = args;
	}

	public final Bundle getArguments() {
		return arguments;
	}

	public void setTargetFragment(Fragment f, int code) {
		target = f;
		targetCode = code;
	}

	public final Fragment getTargetFragment() {
		return target;
	}

	public final int getTargetRequestCode() {
		return targetCode;
	}

	public final Fragment getParentFragment() {
		return null;
	}

	public final int getId() {
		return containerId;
	}

	public final String getTag() {
		return tag;
	}

	public final boolean isAdded() {
		return activity != null && activity.fragments.contains(this);
	}

	public final boolean isDetached() {
		return false;
	}

	public final boolean isHidden() {
		return hidden;
	}

	public final boolean isVisible() {
		return isAdded() && !hidden && view != null;
	}

	public final boolean isResumed() {
		return state == RESUMED;
	}

	public final boolean isRemoving() {
		return false;
	}

	public final boolean isInLayout() {
		return false;
	}

	public void setRetainInstance(boolean retain) {}

	public final boolean getRetainInstance() {
		return false;
	}

	public void setUserVisibleHint(boolean visible) {}
	public void setMenuVisibility(boolean visible) {}
	public void registerForContextMenu(View view) {}
	public void unregisterForContextMenu(View view) {}

	public void startActivity(Intent intent) {
		activity.startActivity(intent);
	}

	public void startActivityForResult(Intent intent, int code) {
		activity.startActivityForResult(intent, code);
	}

	public final void requestPermissions(String[] permissions, int code) {
		activity.requestPermissions(permissions, code);
	}
}
