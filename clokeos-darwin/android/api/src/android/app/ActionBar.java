// ClokeOS: ersetzt ATLs leere Klasse. Die Leiste selbst ist eine android.widget.Toolbar über dem Inhalt der Activity.
package android.app;

import android.atl.BarIcon;
import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.util.AttributeSet;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.SpinnerAdapter;
import android.widget.TextView;
import android.widget.Toolbar;
import java.util.ArrayList;
import java.util.List;

public class ActionBar {
	public static final int DISPLAY_USE_LOGO = 1, DISPLAY_SHOW_HOME = 2, DISPLAY_HOME_AS_UP = 4, DISPLAY_SHOW_TITLE = 8, DISPLAY_SHOW_CUSTOM = 16;
	public static final int NAVIGATION_MODE_STANDARD = 0, NAVIGATION_MODE_LIST = 1, NAVIGATION_MODE_TABS = 2;
	private static final int COLOR_PRIMARY = 0x01010433;

	public interface OnMenuVisibilityListener {
		void onMenuVisibilityChanged(boolean visible);
	}

	public interface OnNavigationListener {
		boolean onNavigationItemSelected(int position, long id);
	}

	public interface TabListener {
		void onTabSelected(Tab tab, FragmentTransaction ft);
		void onTabUnselected(Tab tab, FragmentTransaction ft);
		void onTabReselected(Tab tab, FragmentTransaction ft);
	}

	public static class LayoutParams extends ViewGroup.MarginLayoutParams {
		public int gravity = Gravity.NO_GRAVITY;

		public LayoutParams(Context context, AttributeSet attrs) {
			super(context, attrs);
		}

		public LayoutParams(int width, int height) {
			super(width, height);
		}

		public LayoutParams(int width, int height, int gravity) {
			super(width, height);
			this.gravity = gravity;
		}

		public LayoutParams(int gravity) {
			this(WRAP_CONTENT, MATCH_PARENT, gravity);
		}

		public LayoutParams(ViewGroup.LayoutParams source) {
			super(source);
		}
	}

	private final Activity activity;
	final Toolbar toolbar;
	final LinearLayout view; // Leiste und, falls benutzt, Reiter darunter
	private LinearLayout tabRow;
	private final List<Tab> tabs = new ArrayList<>();
	private Tab selected;
	private FrameLayout customHolder;
	private View custom;
	private int options = DISPLAY_SHOW_TITLE | DISPLAY_SHOW_HOME;
	private int mode;
	private int color;

	ActionBar(Activity activity, Toolbar given) {
		this.activity = activity;
		view = new LinearLayout(activity);
		view.setOrientation(LinearLayout.VERTICAL);
		toolbar = given != null ? given : new Toolbar(activity);
		if (given == null) {
			toolbar.setId(com.android.internal.R.id.action_bar);
			view.addView(toolbar, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
			TypedArray a = activity.obtainStyledAttributes(new int[] {COLOR_PRIMARY});
			setBackground(a.getColor(0, 0xff263238));
			a.recycle();
		}
	}

	// Titel und Zeichen weiß auf dunklem und schwarz auf hellem Grund
	private void setBackground(int c) {
		view.setBackgroundColor(c);
		int light = ((c >> 16 & 255) * 299 + (c >> 8 & 255) * 587 + (c & 255) * 114) / 1000;
		color = light < 160 ? 0xffffffff : 0xff202020;
		toolbar.setBarColor(color);
	}

	private Drawable upIcon;

	private void apply(int changed) {
		if ((changed & DISPLAY_HOME_AS_UP) != 0)
			toolbar.setNavigationIcon((options & DISPLAY_HOME_AS_UP) != 0 ? upIcon != null ? upIcon : new BarIcon(BarIcon.BACK, color) : null);
		if ((changed & DISPLAY_SHOW_TITLE) != 0)
			toolbar.showTitle((options & DISPLAY_SHOW_TITLE) != 0);
		if ((changed & DISPLAY_SHOW_CUSTOM) != 0 && customHolder != null)
			customHolder.setVisibility((options & DISPLAY_SHOW_CUSTOM) != 0 ? View.VISIBLE : View.GONE);
	}

	public void setDisplayOptions(int options) {
		setDisplayOptions(options, 31);
	}

	public void setDisplayOptions(int value, int mask) {
		int old = options;
		options = options & ~mask | value & mask;
		apply(old ^ options);
	}

	public int getDisplayOptions() {
		return options;
	}

	public void setDisplayHomeAsUpEnabled(boolean on) {
		setDisplayOptions(on ? DISPLAY_HOME_AS_UP : 0, DISPLAY_HOME_AS_UP);
	}

	public void setDisplayShowTitleEnabled(boolean on) {
		setDisplayOptions(on ? DISPLAY_SHOW_TITLE : 0, DISPLAY_SHOW_TITLE);
	}

	public void setDisplayShowCustomEnabled(boolean on) {
		setDisplayOptions(on ? DISPLAY_SHOW_CUSTOM : 0, DISPLAY_SHOW_CUSTOM);
	}

	public void setDisplayShowHomeEnabled(boolean on) {}
	public void setDisplayUseLogoEnabled(boolean on) {}
	public void setHomeButtonEnabled(boolean on) {}
	public void setHomeActionContentDescription(int res) {}
	public void setHomeActionContentDescription(CharSequence s) {}

	public void setHomeAsUpIndicator(int res) {
		setHomeAsUpIndicator(res != 0 ? activity.getDrawable(res) : null);
	}

	public void setHomeAsUpIndicator(Drawable icon) {
		upIcon = icon;
		apply(DISPLAY_HOME_AS_UP);
	}

	public void setCustomView(View v) {
		setCustomView(v, null);
	}

	public void setCustomView(View v, LayoutParams params) {
		if (customHolder == null) {
			customHolder = new FrameLayout(activity);
			toolbar.addView(customHolder, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
			apply(DISPLAY_SHOW_CUSTOM);
		}
		customHolder.removeAllViews();
		custom = v;
		if (v instanceof TextView)
			((TextView)v).setTextColor(color);
		if (v != null)
			customHolder.addView(v, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
	}

	public void setCustomView(int res) {
		setCustomView(LayoutInflater.from(activity).inflate(res, toolbar, false));
	}

	public View getCustomView() {
		return custom;
	}

	public void setTitle(CharSequence title) {
		toolbar.setTitle(title);
		if ((options & DISPLAY_SHOW_TITLE) == 0)
			toolbar.showTitle(false);
	}

	public void setTitle(int res) {
		setTitle(activity.getText(res));
	}

	public CharSequence getTitle() {
		return toolbar.getTitle();
	}

	public void setSubtitle(CharSequence subtitle) {
		toolbar.setSubtitle(subtitle);
	}

	public void setSubtitle(int res) {
		setSubtitle(activity.getText(res));
	}

	public CharSequence getSubtitle() {
		return toolbar.getSubtitle();
	}

	public void setIcon(int res) {}
	public void setIcon(Drawable icon) {}
	public void setLogo(int res) {}
	public void setLogo(Drawable logo) {}

	public void setBackgroundDrawable(Drawable d) {
		if (d instanceof ColorDrawable)
			setBackground(((ColorDrawable)d).getColor());
		else
			view.setBackgroundDrawable(d);
	}

	public void setStackedBackgroundDrawable(Drawable d) {}
	public void setSplitBackgroundDrawable(Drawable d) {}
	public void setElevation(float elevation) {}

	public float getElevation() {
		return 0;
	}

	public void setHideOnContentScrollEnabled(boolean on) {}
	public void setHideOffset(int offset) {}

	public void show() {
		view.setVisibility(View.VISIBLE);
	}

	public void hide() {
		view.setVisibility(View.GONE);
	}

	public boolean isShowing() {
		return view.getVisibility() == View.VISIBLE;
	}

	public int getHeight() {
		return view.getHeight();
	}

	public Context getThemedContext() {
		return activity;
	}

	public void addOnMenuVisibilityListener(OnMenuVisibilityListener l) {}
	public void removeOnMenuVisibilityListener(OnMenuVisibilityListener l) {}

	public void setListNavigationCallbacks(SpinnerAdapter adapter, OnNavigationListener l) {}

	public int getNavigationMode() {
		return mode;
	}

	public void setNavigationMode(int mode) {
		this.mode = mode;
		if (tabRow != null)
			tabRow.setVisibility(mode == NAVIGATION_MODE_TABS ? View.VISIBLE : View.GONE);
	}

	public void setSelectedNavigationItem(int position) {
		if (mode == NAVIGATION_MODE_TABS)
			selectTab(tabs.get(position));
	}

	public int getSelectedNavigationIndex() {
		return tabs.indexOf(selected);
	}

	public int getNavigationItemCount() {
		return tabs.size();
	}

	// Reiter
	public class Tab {
		private final TextView label = new TextView(activity);
		private TabListener listener;
		private CharSequence text;
		private Object tag;
		private View customView;

		public Tab setText(CharSequence s) {
			text = s;
			label.setText(s);
			return this;
		}

		public Tab setText(int res) {
			return setText(activity.getText(res));
		}

		public CharSequence getText() {
			return text;
		}

		public Tab setTabListener(TabListener l) {
			listener = l;
			return this;
		}

		public Tab setTag(Object o) {
			tag = o;
			return this;
		}

		public Object getTag() {
			return tag;
		}

		public Tab setIcon(int res) {
			return this;
		}

		public Tab setIcon(Drawable icon) {
			return this;
		}

		public Tab setContentDescription(CharSequence s) {
			return this;
		}

		public Tab setContentDescription(int res) {
			return this;
		}

		public Tab setCustomView(View v) {
			customView = v;
			return this;
		}

		public View getCustomView() {
			return customView;
		}

		public int getPosition() {
			return tabs.indexOf(this);
		}

		public void select() {
			selectTab(this);
		}
	}

	public Tab newTab() {
		return new Tab();
	}

	public void addTab(Tab tab) {
		addTab(tab, tabs.isEmpty());
	}

	public void addTab(Tab tab, int position) {
		addTab(tab, position, tabs.isEmpty());
	}

	public void addTab(Tab tab, boolean select) {
		addTab(tab, tabs.size(), select);
	}

	public void addTab(final Tab tab, int position, boolean select) {
		if (tabRow == null) {
			tabRow = new LinearLayout(activity);
			view.addView(tabRow, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
			setNavigationMode(mode);
		}
		tabs.add(position, tab);
		int p = (int)(12 * activity.getResources().getDisplayMetrics().density);
		tab.label.setPadding(p, p, p, p);
		tab.label.setTextColor(color);
		tab.label.setAlpha(.6f);
		tab.label.setOnClickListener(new View.OnClickListener() {
			@Override
			public void onClick(View v) {
				selectTab(tab);
			}
		});
		tabRow.addView(tab.label, position, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
		if (select)
			selectTab(tab);
	}

	public void selectTab(Tab tab) {
		FragmentTransaction ft = activity.getFragmentManager().beginTransaction();
		if (tab == selected) {
			if (tab != null && tab.listener != null)
				tab.listener.onTabReselected(tab, ft);
		} else {
			if (selected != null) {
				selected.label.setAlpha(.6f);
				if (selected.listener != null)
					selected.listener.onTabUnselected(selected, ft);
			}
			selected = tab;
			if (tab != null) {
				tab.label.setAlpha(1f);
				if (tab.listener != null)
					tab.listener.onTabSelected(tab, ft);
			}
		}
		ft.commit();
	}

	public Tab getSelectedTab() {
		return selected;
	}

	public Tab getTabAt(int index) {
		return tabs.get(index);
	}

	public int getTabCount() {
		return tabs.size();
	}

	public void removeTab(Tab tab) {
		removeTabAt(tabs.indexOf(tab));
	}

	public void removeTabAt(int index) {
		Tab tab = tabs.remove(index);
		tabRow.removeView(tab.label);
		if (tab == selected) {
			selected = null;
			if (!tabs.isEmpty())
				selectTab(tabs.get(Math.max(0, index - 1)));
		}
	}

	public void removeAllTabs() {
		tabs.clear();
		selected = null;
		if (tabRow != null)
			tabRow.removeAllViews();
	}
}
