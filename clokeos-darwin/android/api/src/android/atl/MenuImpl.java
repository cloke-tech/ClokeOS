// ClokeOS: Menü einer App als reine Java-Daten. Aktionsleiste (Toolbar) und PopupMenu zeigen es an.
package android.atl;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.drawable.Drawable;
import android.view.Menu;
import android.view.MenuItem;
import android.view.SubMenu;
import java.util.ArrayList;
import java.util.List;

public class MenuImpl implements SubMenu {
	public interface Listener {
		void menuChanged();
	}

	public final Context context;
	public final List<MenuItemImpl> items = new ArrayList<>();
	public Listener listener;
	private final MenuItemImpl owner; // Eintrag, zu dem dieses Untermenü gehört

	public MenuImpl(Context context) {
		this(context, null);
	}

	MenuImpl(Context context, MenuItemImpl owner) {
		this.context = context;
		this.owner = owner;
	}

	void changed() {
		if (owner != null)
			owner.menu.changed();
		else if (listener != null)
			listener.menuChanged();
	}

	private MenuItemImpl insert(int group, int id, int order, CharSequence title) {
		MenuItemImpl item = new MenuItemImpl(this, group, id, order, title);
		int at = items.size();
		while (at > 0 && items.get(at - 1).order > order)
			at--;
		items.add(at, item);
		changed();
		return item;
	}

	@Override
	public MenuItem add(int group, int id, int order, CharSequence title) {
		return insert(group, id, order, title);
	}

	@Override
	public MenuItem add(int group, int id, int order, int title) {
		return insert(group, id, order, context.getText(title));
	}

	@Override
	public MenuItem add(int title) {
		return add(0, 0, 0, title);
	}

	@Override
	public MenuItem add(CharSequence title) {
		return add(0, 0, 0, title);
	}

	@Override
	public SubMenu addSubMenu(int group, int id, int order, CharSequence title) {
		MenuItemImpl item = insert(group, id, order, title);
		item.subMenu = new MenuImpl(context, item);
		return item.subMenu;
	}

	@Override
	public SubMenu addSubMenu(int group, int id, int order, int title) {
		return addSubMenu(group, id, order, context.getText(title));
	}

	@Override
	public SubMenu addSubMenu(int title) {
		return addSubMenu(0, 0, 0, title);
	}

	@Override
	public MenuItem findItem(int id) {
		for (MenuItemImpl item : items) {
			if (item.id == id)
				return item;
			MenuItem found = item.subMenu != null ? item.subMenu.findItem(id) : null;
			if (found != null)
				return found;
		}
		return null;
	}

	@Override
	public MenuItem getItem(int index) {
		return items.get(index);
	}

	@Override
	public void clear() {
		items.clear();
		changed();
	}

	@Override
	public void removeGroup(int group) {
		for (int i = items.size() - 1; i >= 0; i--)
			if (items.get(i).group == group)
				items.remove(i);
		changed();
	}

	@Override
	public void removeItem(int id) {
		for (int i = 0; i < items.size(); i++)
			if (items.get(i).id == id) {
				items.remove(i);
				break;
			}
		changed();
	}

	@Override
	public void setGroupCheckable(int group, boolean checkable, boolean exclusive) {
		for (MenuItemImpl item : items)
			if (item.group == group) {
				item.checkable = checkable;
				item.exclusive = exclusive;
			}
		changed();
	}

	@Override
	public void setGroupVisible(int group, boolean visible) {
		for (MenuItemImpl item : items)
			if (item.group == group)
				item.visible = visible;
		changed();
	}

	public void setGroupEnabled(int group, boolean enabled) {
		for (MenuItemImpl item : items)
			if (item.group == group)
				item.enabled = enabled;
		changed();
	}

	@Override
	public int size() {
		return items.size();
	}

	@Override
	public boolean hasVisibleItems() {
		for (MenuItemImpl item : items)
			if (item.visible)
				return true;
		return false;
	}

	@Override
	public int addIntentOptions(int group, int id, int order, ComponentName caller, Intent[] specifics, Intent intent, int flags, MenuItem[] out) {
		return 0;
	}

	@Override
	public void close() {}

	public void setQwertyMode(boolean qwerty) {}

	// SubMenu
	@Override
	public MenuItem getItem() {
		return owner;
	}

	@Override
	public void clearHeader() {}

	@Override
	public SubMenu setIcon(Drawable icon) {
		owner.setIcon(icon);
		return this;
	}

	public SubMenu setIcon(int icon) {
		owner.setIcon(icon);
		return this;
	}

	public SubMenu setHeaderTitle(CharSequence title) {
		return this;
	}

	public SubMenu setHeaderTitle(int title) {
		return this;
	}
}
