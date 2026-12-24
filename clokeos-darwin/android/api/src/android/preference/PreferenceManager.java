package android.preference;

import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.XmlResourceParser;
import android.util.AttributeSet;
import android.util.Xml;
import java.lang.reflect.Constructor;
import org.xmlpull.v1.XmlPullParser;

public class PreferenceManager {
	public static final String KEY_HAS_SET_DEFAULT_VALUES = "_has_set_default_values";

	interface TreeClick {
		boolean onPreferenceTreeClick(PreferenceScreen screen, Preference preference);
	}

	private final Context context;
	private String name;
	private int mode;
	private PreferenceScreen screen;
	TreeClick click;

	PreferenceManager(Context context) {
		this.context = context;
		name = getDefaultSharedPreferencesName(context);
	}

	private static String getDefaultSharedPreferencesName(Context context) {
		return context.getPackageName() + "_preferences";
	}

	public static SharedPreferences getDefaultSharedPreferences(Context context) {
		return context.getSharedPreferences(getDefaultSharedPreferencesName(context), 0);
	}

	public static void setDefaultValues(Context context, int res, boolean again) {
		setDefaultValues(context, getDefaultSharedPreferencesName(context), 0, res, again);
	}

	public static void setDefaultValues(Context context, String name, int mode, int res, boolean again) {
		SharedPreferences done = context.getSharedPreferences(KEY_HAS_SET_DEFAULT_VALUES, 0);
		if (!again && done.getBoolean(name, false))
			return;
		PreferenceManager m = new PreferenceManager(context);
		m.setSharedPreferencesName(name);
		m.setSharedPreferencesMode(mode);
		try {
			m.inflateFromResource(context, res, null);
		} catch (RuntimeException e) { // eigene Einträge der App brauchen oft eine Activity
			e.printStackTrace();
		}
		done.edit().putBoolean(name, true).apply();
	}

	public SharedPreferences getSharedPreferences() {
		return context.getSharedPreferences(name, mode);
	}

	public void setSharedPreferencesName(String name) {
		this.name = name;
	}

	public String getSharedPreferencesName() {
		return name;
	}

	public void setSharedPreferencesMode(int mode) {
		this.mode = mode;
	}

	public int getSharedPreferencesMode() {
		return mode;
	}

	public PreferenceScreen createPreferenceScreen(Context context) {
		PreferenceScreen s = new PreferenceScreen(context, null);
		s.manager = this;
		return s;
	}

	public Preference findPreference(CharSequence key) {
		return screen != null ? screen.findPreference(key) : null;
	}

	PreferenceScreen getPreferenceScreen() {
		return screen;
	}

	void setPreferenceScreen(PreferenceScreen screen) {
		this.screen = screen;
	}

	boolean treeClick(Preference p) {
		return click != null && click.onPreferenceTreeClick(screen, p);
	}

	/** Liest res/xml/...; vorhandene Einträge in root bleiben */
	PreferenceScreen inflateFromResource(Context context, int res, PreferenceScreen root) {
		XmlResourceParser parser = context.getResources().getXml(res);
		try {
			AttributeSet attrs = Xml.asAttributeSet(parser);
			int type;
			while ((type = parser.next()) != XmlPullParser.START_TAG)
				if (type == XmlPullParser.END_DOCUMENT)
					throw new RuntimeException("Keine Einstellungen in " + res);
			Preference top = create(context, parser.getName(), attrs);
			if (root == null)
				root = (PreferenceScreen)top;
			children(context, parser, attrs, root);
		} catch (RuntimeException e) {
			throw e;
		} catch (Exception e) {
			throw new RuntimeException(e);
		} finally {
			parser.close();
		}
		if (root.manager == null)
			root.onAttachedToHierarchy(this);
		root.initDependencies(root);
		return root;
	}

	private void children(Context context, XmlPullParser parser, AttributeSet attrs, PreferenceGroup to) throws Exception {
		int depth = parser.getDepth(), type;
		while (((type = parser.next()) != XmlPullParser.END_TAG || parser.getDepth() > depth) && type != XmlPullParser.END_DOCUMENT) {
			if (type != XmlPullParser.START_TAG)
				continue;
			String tag = parser.getName();
			if (tag.equals("intent")) {
				to.setIntent(android.content.Intent.parseIntent(context.getResources(), parser, attrs));
				continue;
			}
			if (tag.equals("extra")) {
				skip(parser);
				continue;
			}
			Preference p = create(context, tag, attrs);
			if (p instanceof PreferenceGroup) {
				children(context, parser, attrs, (PreferenceGroup)p);
			} else {
				int inner = parser.getDepth();
				while ((type = parser.next()) != XmlPullParser.END_TAG || parser.getDepth() > inner)
					if (type == XmlPullParser.START_TAG && parser.getName().equals("intent"))
						p.setIntent(android.content.Intent.parseIntent(context.getResources(), parser, attrs));
			}
			to.addPreference(p);
		}
	}

	private static void skip(XmlPullParser parser) throws Exception {
		int depth = parser.getDepth();
		while (parser.next() != XmlPullParser.END_TAG || parser.getDepth() > depth) {
		}
	}

	private static Preference create(Context context, String tag, AttributeSet attrs) throws ReflectiveOperationException {
		Class<?> c = context.getClassLoader().loadClass(tag.indexOf('.') < 0 ? "android.preference." + tag : tag);
		Constructor<?> n = c.getDeclaredConstructor(Context.class, AttributeSet.class);
		n.setAccessible(true);
		return (Preference)n.newInstance(context, attrs);
	}
}
