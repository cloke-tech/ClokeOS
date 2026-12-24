// ClokeOS: ein Menüeintrag, siehe MenuImpl
package android.atl;

import android.content.Intent;
import android.content.res.ColorStateList;
import android.graphics.drawable.Drawable;
import android.view.LayoutInflater;
import android.view.MenuItem;
import android.view.SubMenu;
import android.view.View;
import android.widget.FrameLayout;

public class MenuItemImpl implements MenuItem {
	public static final int NEVER = 0, IF_ROOM = 1, ALWAYS = 2, WITH_TEXT = 4, COLLAPSE = 8;

	final MenuImpl menu;
	public final int group, id, order;
	public CharSequence title;
	private CharSequence condensed;
	public Drawable icon;
	public Intent intent;
	public MenuImpl subMenu;
	public View actionView;
	public int showAs = NEVER;
	public boolean visible = true, enabled = true, checkable, exclusive, checked, expanded;
	private OnMenuItemClickListener click;
	private OnActionExpandListener expand;
	private char alpha, numeric;

	MenuItemImpl(MenuImpl menu, int group, int id, int order, CharSequence title) {
		this.menu = menu;
		this.group = group;
		this.id = id;
		this.order = order;
		this.title = title;
	}

	/** Eigener Empfänger des Eintrags: true, wenn er das Ereignis verbraucht hat */
	public boolean invoke() {
		return click != null && click.onMenuItemClick(this);
	}

	private MenuItem changed() {
		menu.changed();
		return this;
	}

	@Override
	public MenuItem setIcon(int res) {
		return setIcon(res != 0 ? menu.context.getDrawable(res) : null);
	}

	@Override
	public MenuItem setIcon(Drawable icon) {
		this.icon = icon;
		return changed();
	}

	@Override
	public Drawable getIcon() {
		return icon;
	}

	@Override
	public MenuItem setIconTintList(ColorStateList tint) {
		return this;
	}

	@Override
	public MenuItem setVisible(boolean visible) {
		if (this.visible == visible)
			return this;
		this.visible = visible;
		return changed();
	}

	@Override
	public boolean isVisible() {
		return visible;
	}

	@Override
	public MenuItem setEnabled(boolean enabled) {
		if (this.enabled == enabled)
			return this;
		this.enabled = enabled;
		return changed();
	}

	@Override
	public boolean isEnabled() {
		return enabled;
	}

	@Override
	public MenuItem setCheckable(boolean checkable) {
		this.checkable = checkable;
		return changed();
	}

	@Override
	public boolean isCheckable() {
		return checkable;
	}

	@Override
	public MenuItem setChecked(boolean checked) {
		if (exclusive && checked)
			for (MenuItemImpl other : menu.items)
				if (other.group == group)
					other.checked = false;
		this.checked = checked;
		return changed();
	}

	@Override
	public boolean isChecked() {
		return checked;
	}

	@Override
	public MenuItem setTitle(CharSequence title) {
		this.title = title;
		return changed();
	}

	@Override
	public MenuItem setTitle(int res) {
		return setTitle(menu.context.getText(res));
	}

	@Override
	public CharSequence getTitle() {
		return title;
	}

	@Override
	public MenuItem setTitleCondensed(CharSequence title) {
		condensed = title;
		return this;
	}

	@Override
	public CharSequence getTitleCondensed() {
		return condensed != null ? condensed : title;
	}

	@Override
	public MenuItem setActionView(View view) {
		actionView = view;
		return changed();
	}

	@Override
	public MenuItem setActionView(int res) {
		return setActionView(LayoutInflater.from(menu.context).inflate(res, new FrameLayout(menu.context), false));
	}

	@Override
	public View getActionView() {
		return actionView;
	}

	@Override
	public void setShowAsAction(int action) {
		showAs = action < 0 ? NEVER : action;
		menu.changed();
	}

	@Override
	public MenuItem setShowAsActionFlags(int action) {
		setShowAsAction(action);
		return this;
	}

	@Override
	public MenuItem setOnActionExpandListener(OnActionExpandListener listener) {
		expand = listener;
		return this;
	}

	@Override
	public boolean expandActionView() {
		if (actionView == null || expanded || (expand != null && !expand.onMenuItemActionExpand(this)))
			return false;
		for (MenuItemImpl other : menu.items)
			other.collapseActionView();
		expanded = true;
		menu.changed();
		return true;
	}

	@Override
	public boolean collapseActionView() {
		if (!expanded || (expand != null && !expand.onMenuItemActionCollapse(this)))
			return false;
		expanded = false;
		menu.changed();
		return true;
	}

	@Override
	public boolean isActionViewExpanded() {
		return expanded;
	}

	@Override
	public int getItemId() {
		return id;
	}

	@Override
	public int getGroupId() {
		return group;
	}

	@Override
	public int getOrder() {
		return order;
	}

	@Override
	public MenuItem setOnMenuItemClickListener(OnMenuItemClickListener listener) {
		click = listener;
		return this;
	}

	@Override
	public SubMenu getSubMenu() {
		return subMenu;
	}

	@Override
	public boolean hasSubMenu() {
		return subMenu != null;
	}

	@Override
	public MenuItem setIntent(Intent intent) {
		this.intent = intent;
		return this;
	}

	@Override
	public Intent getIntent() {
		return intent;
	}

	@Override
	public MenuItem setAlphabeticShortcut(char c) {
		alpha = c;
		return this;
	}

	@Override
	public char getAlphabeticShortcut() {
		return alpha;
	}

	@Override
	public MenuItem setNumericShortcut(char c) {
		numeric = c;
		return this;
	}

	@Override
	public char getNumericShortcut() {
		return numeric;
	}

	@Override
	public MenuItem setShortcut(char numeric, char alpha) {
		this.numeric = numeric;
		this.alpha = alpha;
		return this;
	}
}
