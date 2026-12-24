// ClokeOS: Zugang zu den nativen Zusätzen in libclokeos-atl.so (android/atl-native.c). Texte gehen als UTF-8 hinüber, Stellen als
// Anzahl von Unicode-Zeichen.
package android.atl;

import android.content.Context;
import android.content.res.TypedArray;
import android.view.View;
import android.view.ViewTreeObserver;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

public final class ClokeNative {
	/** Vom nativen Code gerufen, wenn sich der Text geändert hat */
	public interface Listener {
		void textChanged();
	}

	/** Vom nativen Code gerufen, wenn sich der sichtbare Ausschnitt verschoben hat */
	public interface ScrollListener {
		void scrolled(int x, int y);
	}

	private static boolean loaded;

	public static boolean available() {
		if (!loaded) {
			try {
				System.load("/usr/lib/clokeos/libclokeos-atl.so");
				loaded = true;
			} catch (UnsatisfiedLinkError e) {
				e.printStackTrace();
			}
		}
		return loaded;
	}

	public static native long create(Object view, Listener listener);
	private static native byte[] nativeText(long widget);
	private static native void nativeSetText(long widget, byte[] text);
	private static native void nativeHint(long widget, byte[] text);
	public static native void select(long widget, int start, int end);
	public static native long selection(long widget);
	public static native void style(long widget, int px, boolean mono, int color, boolean hasColor, boolean underline);
	/** Höhe des Textes bei dieser Breite (-1: kein Umbruch), auch bevor GTK das Feld ausgelegt hat */
	public static native int textHeight(long widget, int width);
	/** Farben im Text, je vier Zahlen: Anfang, Ende, Art (0 Schrift, 1 Hintergrund), Farbe */
	public static native void colors(long widget, int[] marks, int count);
	public static native void centerButton(long widget);
	/** Ebene Abbildung x' = a x + c y + tx, y' = b x + d y + ty an einen GtkSnapshot anhängen */
	public static native void concat(long snapshot, float a, float b, float c, float d, float tx, float ty);
	/** Bild als JPEG; null, wenn GdkPixbuf keines schreiben kann */
	public static native byte[] jpeg(long texture, int quality);
	/** Zeilenzahl eines Textes (max < 1: beliebig viele); cut: wo Auslassungspunkte stehen, 1 Anfang, 2 Mitte, 3 Ende */
	public static native void lines(long widget, int max, boolean single, int cut);
	public static native void focus(long widget);
	private static native void nativeDark(long widget, boolean on);

	/** Knöpfe und Menüs folgen dem Design der App, nicht dem des Systems */
	public static void followTheme(View decor, Context context) {
		if (!available())
			return;
		TypedArray a = context.obtainStyledAttributes(new int[] {android.R.attr.colorBackground});
		int c = a.getColor(0, 0xffffffff);
		a.recycle();
		nativeDark(decor.widget, (c >> 16 & 255) * 3 + (c >> 8 & 255) * 6 + (c & 255) < 1280);
	}
	public static native void wrap(long widget, boolean on);
	public static native int offsetAt(long widget, int x, int y);
	public static native long place(long widget, int offset);
	public static native long horizontalScroller();
	public static native void scrollerChild(long widget, long child);
	public static native void showPopover(long popover, long anchor, int x, int y, int width, int height);
	public static native void watchScroll(long widget, ScrollListener listener);
	public static native void scrollTo(long widget, int x, int y);
	public static native void editable(long widget, boolean on);

	/** wie Activity.nativeStartActivity, aber onCreate bekommt den gesicherten Zustand */
	public static native void startActivity(Class<?> activityClass, Object activity, Object state);
	private static native void nativeCharsets(Class<?> converter, String[] names);

	/** Charset.availableCharsets() bricht in ART von Alpine ab, weil ICU auch Namen wie "x-UTF-16,version=1" nennt; die fallen weg. */
	public static void fixCharsets() {
		try {
			Class<?> converter = Class.forName("libcore.icu.NativeConverter");
			List<String> names = new ArrayList<>();
			for (String name : (String[])converter.getMethod("getAvailableCharsetNames").invoke(null))
				if (name.indexOf(',') < 0)
					names.add(name);
			if (available())
				nativeCharsets(converter, names.toArray(new String[0]));
		} catch (ReflectiveOperationException e) {
			e.printStackTrace();
		}
	}

	/** ViewTreeObserver.dispatchOnScrollChanged gehört dem Paket android.view */
	public static void tellScrollObservers(View view) {
		try {
			Method m = ViewTreeObserver.class.getDeclaredMethod("dispatchOnScrollChanged");
			m.setAccessible(true);
			m.invoke(view.getViewTreeObserver());
		} catch (ReflectiveOperationException e) {
			e.printStackTrace();
		}
	}

	public static String text(long widget) {
		return new String(nativeText(widget), StandardCharsets.UTF_8);
	}

	public static void setText(long widget, String text) {
		nativeSetText(widget, text.getBytes(StandardCharsets.UTF_8));
	}

	public static void hint(long widget, String text) {
		nativeHint(widget, text.getBytes(StandardCharsets.UTF_8));
	}

	private ClokeNative() {}
}
