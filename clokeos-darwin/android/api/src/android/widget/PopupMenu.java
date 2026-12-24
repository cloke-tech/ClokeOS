// ClokeOS: ersetzt ATLs PopupMenu. Das Menü ist ein MenuImpl (kann alles, was die Schnittstelle verlangt); erst beim Zeigen
// entsteht daraus über ATLs vorhandene native Funktionen ein GTK-Menü.
package android.widget;

import android.atl.ClokeNative;
import android.atl.MenuImpl;
import android.atl.MenuItemImpl;
import android.content.Context;
import android.view.Menu;
import android.view.MenuInflater;
import android.view.MenuItem;
import android.view.View;
import java.util.ArrayList;
import java.util.List;

public class PopupMenu {
	public interface OnMenuItemClickListener {
		boolean onMenuItemClick(MenuItem item);
	}

	public interface OnDismissListener {
		void onDismiss(PopupMenu menu);
	}

	private final Context context;
	private final View anchor;
	private MenuImpl menu;
	private OnMenuItemClickListener click;
	private final List<MenuItemImpl> shown = new ArrayList<>(); // Nummer im GTK-Menü -> Eintrag

	public PopupMenu(Context context, View anchor) {
		this(context, anchor, 0);
	}

	public PopupMenu(Context context, View anchor, int gravity) {
		this(context, anchor, gravity, 0, 0);
	}

	public PopupMenu(Context context, View anchor, int gravity, int popupStyleAttr, int popupStyleRes) {
		this.context = context;
		this.anchor = anchor;
		menu = new MenuImpl(context);
	}

	protected native long native_init();
	protected native void native_insertItem(long menu, int position, String item, int id);
	protected native void native_insertSubmenu(long menu, int position, String item, long submenu);
	protected native void native_removeItem(long menu, int position);
	protected native long native_buildPopover(long menu);
	protected native void native_show(long popover, long anchor);

	// Aufruf aus nativem Code
	protected void menuItemClickCallback(final int id) {
		MenuItemImpl item = shown.get(id);
		if (item.enabled && !item.invoke() && click != null)
			click.onMenuItemClick(item);
	}

	private long build(MenuImpl from, boolean skipActions) {
		long to = native_init();
		int position = 0;
		for (MenuItemImpl item : from.items) {
			if (!item.visible || (skipActions && item.actionView == null && inBar.contains(item)))
				continue;
			String title = String.valueOf(item.title);
			if (item.checkable)
				title = (item.checked ? "\u2713 " : "\u2003 ") + title;
			if (item.subMenu != null) {
				native_insertSubmenu(to, position++, title, build(item.subMenu, false));
			} else {
				shown.add(item);
				native_insertItem(to, position++, title, shown.size() - 1);
			}
		}
		return to;
	}

	private List<MenuItemImpl> inBar = new ArrayList<>();

	private boolean atEnd;

	/** Überlauf der Aktionsleiste: das Menü der Leiste ohne die Einträge, die dort schon als Knopf stehen; es hängt am rechten Rand der
	 *  Leiste, denn ihre Knöpfe sind beim Öffnen gerade neu und haben noch keinen Platz */
	void showOverflow(MenuImpl menu, List<MenuItemImpl> inBar) {
		this.menu = menu;
		this.inBar = inBar;
		atEnd = true;
		show();
	}

	public void show() {
		shown.clear();
		long popover = native_buildPopover(build(menu, true));
		int knob = (int)(48 * context.getResources().getDisplayMetrics().density);
		if (atEnd && ClokeNative.available())
			ClokeNative.showPopover(popover, anchor.widget, anchor.getWidth() - knob, 0, knob, anchor.getHeight());
		else
			native_show(popover, anchor.widget);
	}

	public void dismiss() {}

	public Menu getMenu() {
		return menu;
	}

	public MenuInflater getMenuInflater() {
		return new MenuInflater(context);
	}

	public void inflate(int res) {
		getMenuInflater().inflate(res, menu);
	}

	public void setOnMenuItemClickListener(OnMenuItemClickListener listener) {
		click = listener;
	}

	public void setOnDismissListener(OnDismissListener listener) {}

	public void setGravity(int gravity) {}

	public void setForceShowIcon(boolean force) {}
}
