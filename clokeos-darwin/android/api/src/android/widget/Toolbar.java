// ClokeOS: ersetzt ATLs leere Toolbar. Dient auch als Aktionsleiste einer Activity (android.app.ActionBar).
package android.widget;

import android.atl.BarIcon;
import android.R;
import android.atl.MenuImpl;
import android.atl.MenuItemImpl;
import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.drawable.Drawable;
import android.util.AttributeSet;
import android.view.Gravity;
import android.view.Menu;
import android.view.MenuInflater;
import android.view.MenuItem;
import android.view.View;
import java.util.ArrayList;
import java.util.List;

public class Toolbar extends LinearLayout implements MenuImpl.Listener {
	public interface OnMenuItemClickListener {
		boolean onMenuItemClick(MenuItem item);
	}

	/** Wird vor dem Öffnen des Überlaufmenüs gerufen (Activity.onPrepareOptionsMenu) */
	public interface Prepare {
		void prepareMenu(Menu menu);
	}

	private static final int ROOM = 3; // so viele Knöpfe "falls Platz ist"

	private ImageView nav;
	private LinearLayout texts, actions;
	private TextView title, subtitle;
	private final ArrayList<View> covered = new ArrayList<>(); // von einer offenen Aktionsansicht verdeckt
	private MenuImpl menu;
	private OnMenuItemClickListener click;
	private OnClickListener navClick;
	private Drawable navIcon;
	private int color;
	private boolean pending, preparing;
	private final List<MenuItemImpl> inBar = new ArrayList<>();
	public Prepare prepare;

	public Toolbar(Context context) {
		this(context, null);
	}

	public Toolbar(Context context, AttributeSet attrs) {
		this(context, attrs, 0);
	}

	public Toolbar(Context context, AttributeSet attrs, int defStyleAttr) {
		this(context, attrs, defStyleAttr, 0);
	}

	public Toolbar(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
		super(context, attrs, defStyleAttr, defStyleRes);
		setOrientation(HORIZONTAL);
		setGravity(Gravity.CENTER_VERTICAL);
		setMinimumHeight(dp(48));
		color = textColor(context);
		if (attrs != null) {
			TypedArray a = context.obtainStyledAttributes(attrs, new int[] {R.attr.title});
			if (a.hasValue(0))
				setTitle(a.getText(0));
			a.recycle();
		}
	}

	static int textColor(Context context) {
		TypedArray a = context.obtainStyledAttributes(new int[] {R.attr.textColorPrimary});
		int c = a.getColor(0, 0xff202020);
		a.recycle();
		return c;
	}

	private int dp(int v) {
		return (int)(v * getContext().getResources().getDisplayMetrics().density + .5f);
	}

	/** Farbe für Titel und Zeichen der Leiste */
	public void setBarColor(int color) {
		this.color = color;
		if (title != null)
			title.setTextColor(color);
		if (subtitle != null)
			subtitle.setTextColor(color);
		update();
	}

	private TextView text(int sp) {
		if (texts == null) {
			texts = new LinearLayout(getContext());
			texts.setOrientation(VERTICAL);
			texts.setPadding(dp(16), 0, dp(8), 0);
			addView(texts, nav != null ? 1 : 0, new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1));
		}
		TextView t = new TextView(getContext());
		t.setTextSize(sp);
		t.setTextColor(color);
		texts.addView(t, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
		return t;
	}

	public void setTitle(CharSequence s) {
		if (title == null) {
			if (s == null)
				return;
			title = text(18);
		}
		title.setText(s == null ? "" : s);
	}

	public void setTitle(int res) {
		setTitle(getContext().getText(res));
	}

	public CharSequence getTitle() {
		return title != null ? title.getText() : null;
	}

	public void setSubtitle(CharSequence s) {
		if (title == null)
			setTitle("");
		if (subtitle == null) {
			if (s == null)
				return;
			subtitle = text(13);
		}
		subtitle.setText(s == null ? "" : s);
		subtitle.setVisibility(s == null || s.length() == 0 ? View.GONE : View.VISIBLE);
	}

	public void setSubtitle(int res) {
		setSubtitle(getContext().getText(res));
	}

	public CharSequence getSubtitle() {
		return subtitle != null ? subtitle.getText() : null;
	}

	public void setTitleTextColor(int c) {
		color = c;
		if (title != null)
			title.setTextColor(c);
	}

	public void setSubtitleTextColor(int c) {
		if (subtitle != null)
			subtitle.setTextColor(c);
	}

	public void setTitleTextAppearance(Context context, int res) {}
	public void setSubtitleTextAppearance(Context context, int res) {}
	public void setContentInsetsRelative(int start, int end) {}
	public void setContentInsetsAbsolute(int left, int right) {}
	public void setPopupTheme(int res) {}
	public void setLogo(int res) {}
	public void setLogo(Drawable logo) {}
	public void setOverflowIcon(Drawable icon) {}
	public void setNavigationContentDescription(int res) {}
	public void setNavigationContentDescription(CharSequence s) {}
	public void setCollapsible(boolean collapsible) {}

	/** Titelblock aus- oder einblenden (ActionBar.setDisplayShowTitleEnabled) */
	public void showTitle(boolean show) {
		if (texts != null)
			for (int i = 0; i < texts.getChildCount(); i++) // der Block bleibt, damit die Knöpfe rechts stehen
				texts.getChildAt(i).setVisibility(show ? View.VISIBLE : View.GONE);
	}

	public void setNavigationIcon(int res) {
		setNavigationIcon(res != 0 ? getContext().getDrawable(res) : null);
	}

	public void setNavigationIcon(Drawable icon) {
		navIcon = icon;
		showNav(icon);
	}

	public Drawable getNavigationIcon() {
		return navIcon;
	}

	private void showNav(Drawable icon) {
		if (nav == null) {
			if (icon == null)
				return;
			nav = new ImageView(getContext());
			nav.setPadding(dp(12), dp(12), dp(12), dp(12));
			nav.setOnClickListener(new OnClickListener() {
				@Override
				public void onClick(View v) {
					for (MenuItemImpl item : menu != null ? menu.items : new ArrayList<MenuItemImpl>())
						if (item.expanded) {
							item.collapseActionView();
							return;
						}
					if (navClick != null)
						navClick.onClick(v);
				}
			});
			addView(nav, 0, new LayoutParams(dp(48), dp(48)));
		}
		nav.setImageDrawable(icon);
		nav.setVisibility(icon != null ? View.VISIBLE : View.GONE);
	}

	public void setNavigationOnClickListener(OnClickListener listener) {
		navClick = listener;
	}

	public void setOnMenuItemClickListener(OnMenuItemClickListener listener) {
		click = listener;
	}

	public Menu getMenu() {
		if (menu == null)
			setMenu(new MenuImpl(getContext()));
		return menu;
	}

	public void setMenu(MenuImpl menu) {
		if (this.menu != null)
			this.menu.listener = null;
		this.menu = menu;
		menu.listener = this;
		menuChanged();
	}

	public void inflateMenu(int res) {
		new MenuInflater(getContext()).inflate(res, getMenu());
	}

	// Mehrere Änderungen hintereinander ergeben nur einen Neuaufbau
	@Override
	public void menuChanged() {
		if (pending || preparing)
			return;
		pending = true;
		post(new Runnable() {
			@Override
			public void run() {
				pending = false;
				update();
			}
		});
	}

	private void select(MenuItemImpl item, View anchor) {
		if (!item.enabled)
			return;
		if (item.subMenu != null) {
			PopupMenu popup = new PopupMenu(getContext(), anchor);
			popup.setOnMenuItemClickListener(popupClick);
			popup.showOverflow(item.subMenu, new ArrayList<MenuItemImpl>());
		} else if (item.actionView != null && (item.showAs & MenuItemImpl.COLLAPSE) != 0) {
			item.expandActionView();
		} else if (!item.invoke() && click != null) {
			click.onMenuItemClick(item);
		}
	}

	private final PopupMenu.OnMenuItemClickListener popupClick = new PopupMenu.OnMenuItemClickListener() {
		@Override
		public boolean onMenuItemClick(MenuItem item) {
			MenuItemImpl i = (MenuItemImpl)item;
			if (i.actionView != null && (i.showAs & MenuItemImpl.COLLAPSE) != 0)
				return i.expandActionView();
			return click != null && click.onMenuItemClick(item);
		}
	};

	public boolean showOverflowMenu() {
		if (menu == null || actions == null)
			return false;
		if (prepare != null) {
			preparing = true;
			prepare.prepareMenu(menu);
			preparing = false;
			update();
		}
		PopupMenu popup = new PopupMenu(getContext(), this);
		popup.setOnMenuItemClickListener(popupClick);
		popup.showOverflow(menu, inBar);
		return true;
	}

	private void update() {
		if (menu == null)
			return;
		if (actions == null) {
			actions = new LinearLayout(getContext());
			actions.setGravity(Gravity.CENTER_VERTICAL);
			addView(actions, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
		}
		actions.removeAllViews();
		inBar.clear();
		for (View v : covered)
			v.setVisibility(View.VISIBLE);
		covered.clear();
		MenuItemImpl expanded = null;
		int room = ROOM;
		boolean overflow = false;
		for (MenuItemImpl item : menu.items) {
			if (item.expanded && item.actionView != null)
				expanded = item;
			if (item.visible && (item.showAs & MenuItemImpl.ALWAYS) != 0)
				room--;
		}
		if (expanded != null) {
			// solange sie offen ist, hat die Aktionsansicht die Leiste für sich
			for (int i = 0; i < getChildCount(); i++)
				if (getChildAt(i) != actions && getChildAt(i).getVisibility() == View.VISIBLE)
					covered.add(getChildAt(i));
			for (View v : covered)
				v.setVisibility(View.GONE);
			actions.setLayoutParams(new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1));
			put(expanded.actionView, new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1));
			if (expanded.actionView instanceof SearchView)
				((SearchView)expanded.actionView).open(color, dp(16));
			// Aktionsansicht schließen
			final MenuItemImpl open = expanded;
			icon(new ImageView(getContext()), new BarIcon(BarIcon.CLOSE, color), new OnClickListener() {
				@Override
				public void onClick(View v) {
					open.collapseActionView();
				}
			});
			return;
		}
		actions.setLayoutParams(new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
		for (final MenuItemImpl item : menu.items) {
			if (!item.visible)
				continue;
			boolean show = (item.showAs & MenuItemImpl.ALWAYS) != 0 || ((item.showAs & MenuItemImpl.IF_ROOM) != 0 && room-- > 0);
			if (!show) {
				overflow = true;
				continue;
			}
			inBar.add(item);
			if (item.actionView != null && (item.showAs & MenuItemImpl.COLLAPSE) == 0) {
				put(item.actionView, item.actionView.getLayoutParams() != null ? null : new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
				continue;
			}
			OnClickListener listener = new OnClickListener() {
				@Override
				public void onClick(View v) {
					select(item, v);
				}
			};
			if (item.icon != null) {
				ImageView v = new ImageView(getContext());
				v.setAlpha(item.enabled ? 1f : .4f);
				v.setContentDescription(item.title);
				icon(v, item.icon, listener);
			} else {
				TextView v = new TextView(getContext());
				v.setAlpha(item.enabled ? 1f : .4f);
				glyph(v, String.valueOf(item.title), listener);
			}
		}
		if (overflow)
			icon(new ImageView(getContext()), new BarIcon(BarIcon.MORE, color), new OnClickListener() {
				@Override
				public void onClick(View v) {
					showOverflowMenu();
				}
			});
	}

	private void put(View view, LayoutParams params) {
		if (view.getParent() instanceof android.view.ViewGroup)
			((android.view.ViewGroup)view.getParent()).removeView(view);
		if (params != null)
			actions.addView(view, params);
		else
			actions.addView(view);
	}

	private void icon(ImageView v, Drawable icon, OnClickListener listener) {
		v.setImageDrawable(icon);
		v.setPadding(dp(12), dp(12), dp(12), dp(12));
		v.setOnClickListener(listener);
		actions.addView(v, new LayoutParams(dp(48), dp(48)));
	}

	private void glyph(TextView v, String s, OnClickListener listener) {
		v.setText(s);
		v.setTextSize(s.length() > 1 ? 15 : 22);
		v.setTextColor(color);
		v.setPadding(dp(14), dp(10), dp(14), dp(10));
		v.setOnClickListener(listener);
		actions.addView(v, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
	}
}
