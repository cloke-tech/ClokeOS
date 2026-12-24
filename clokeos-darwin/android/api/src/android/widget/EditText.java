// ClokeOS: ersetzt ATLs EditText. Mehrzeilige Felder sind ein GtkTextView (android.atl.ClokeNative), einzeilige wie bisher ein GtkText.
// getText() liefert einen Text, dessen Änderungen im Feld ankommen.
package android.widget;

import android.atl.ClokeNative;
import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.TypedArray;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.text.BoringLayout;
import android.text.Editable;
import android.text.Layout;
import android.text.SpannableStringBuilder;
import android.text.TextPaint;
import android.text.TextWatcher;
import android.text.style.BackgroundColorSpan;
import android.text.style.CharacterStyle;
import android.text.style.ForegroundColorSpan;
import android.util.AttributeSet;
import android.util.TypedValue;
import com.android.internal.R;
import java.util.ArrayList;
import java.util.List;

public class EditText extends TextView {
	// ohne Anfangswerte: native_constructor läuft vor den Feldern dieser Klasse
	private boolean multi;
	private List<TextWatcher> watchers;
	private String last;
	private Live live;
	private int size, color;
	private boolean mono, hasColor, underline, ownBackground;
	private CharSequence hint;

	public EditText(Context context) {
		super(context);
	}

	public EditText(Context context, AttributeSet attrs) {
		this(context, attrs, 0);
	}

	public EditText(Context context, AttributeSet attrs, int defStyle) {
		this(context, attrs, defStyle, 0);
	}

	public EditText(Context context, AttributeSet attrs, int defStyle, int defStyleRes) {
		super(context, attrs, defStyle, defStyleRes);
	}

	private static boolean wantsLines(Context context, AttributeSet attrs) {
		if (attrs == null)
			return false;
		TypedArray a = context.obtainStyledAttributes(attrs, R.styleable.TextView, 0, 0);
		int type = a.getInt(R.styleable.TextView_inputType, 0);
		boolean single = a.getBoolean(R.styleable.TextView_singleLine, false) || a.getInt(R.styleable.TextView_maxLines, 2) == 1 || a.getInt(R.styleable.TextView_lines, 2) == 1;
		a.recycle();
		if (type != 0)
			return (type & 0xf) == 1 /* Text */ && (type & 0x20000) != 0;
		return !single;
	}

	@Override
	protected long native_constructor(Context context, AttributeSet attrs) {
		multi = getClass() != AutoCompleteTextView.class && getClass() != MultiAutoCompleteTextView.class && wantsLines(context, attrs) && ClokeNative.available();
		if (!multi)
			return native_constructor(context, (Object)attrs);
		last = "";
		TypedArray a = context.obtainStyledAttributes(attrs, R.styleable.TextView, 0, 0);
		ownBackground = attrs.getAttributeValue("http://schemas.android.com/apk/res/android", "background") != null;
		mono = a.getInt(R.styleable.TextView_typeface, 0) == 3;
		a.recycle();
		a = context.obtainStyledAttributes(new int[] {android.R.attr.textColorPrimary});
		hasColor = a.hasValue(0);
		color = a.getColor(0, 0);
		a.recycle();
		long w = ClokeNative.create(this, new ClokeNative.Listener() {
			@Override
			public void textChanged() {
				changed();
			}
		});
		size = (int)TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 16, context.getResources().getDisplayMetrics());
		ClokeNative.style(w, size, mono, color, hasColor, underline);
		return w;
	}

	// gleicher Name wie in ATL, denn daraus ergibt sich der Name der C-Funktion (sie benutzt die Parameter nicht)
	private native long native_constructor(Context context, Object attrs);
	protected native String native_getText(long widget);
	protected native void native_addTextChangedListener(long widget, TextWatcher watcher);
	protected native void native_removeTextChangedListener(long widget, TextWatcher watcher);
	protected native void native_setOnEditorActionListener(long widget, OnEditorActionListener l);
	protected native void native_setText(long widget, String text);
	protected native void native_setHint(long widget, CharSequence s);
	protected native CharSequence native_getHint(long widget);

	private String current() {
		return multi ? ClokeNative.text(widget) : native_getText(widget);
	}

	/** Text des Feldes, der Änderungen zurückschreibt */
	private final class Live extends SpannableStringBuilder {
		private boolean ready, colorsPending;

		Live(CharSequence s) {
			super(s);
			ready = true;
		}

		@Override
		public void setSpan(Object what, int start, int end, int flags) {
			super.setSpan(what, start, end, flags);
			colorsChanged(what);
		}

		@Override
		public void removeSpan(Object what) {
			super.removeSpan(what);
			colorsChanged(what);
		}

		// viele Änderungen hintereinander nur einmal zeigen
		private void colorsChanged(Object what) {
			if (!ready || !multi || colorsPending || !(what instanceof BackgroundColorSpan || what instanceof ForegroundColorSpan))
				return;
			colorsPending = true;
			post(new Runnable() {
				@Override
				public void run() {
					colorsPending = false;
					if (Live.this == live && live.toString().equals(current()))
						showColors(live);
				}
			});
		}

		@Override
		public SpannableStringBuilder replace(int start, int end, CharSequence s, int from, int to) {
			super.replace(start, end, s, from, to);
			if (ready && this == live) {
				int at = start + to - from;
				String text = toString();
				write(text);
				setSelection(Math.min(at, text.length()));
			}
			return this;
		}
	}

	/** Farben an Textstellen: Treffer einer Suche, Syntaxfarben */
	private void showColors(Live text) {
		String s = text.toString();
		CharacterStyle[] spans = text.getSpans(0, s.length(), CharacterStyle.class);
		int[] marks = new int[spans.length * 4]; // Anfang, Ende, Art, Farbe
		int n = 0, at = 0, cp = 0;
		for (CharacterStyle span : spans) {
			boolean back = span instanceof BackgroundColorSpan;
			if (!back && !(span instanceof ForegroundColorSpan))
				continue;
			int start = text.getSpanStart(span), end = text.getSpanEnd(span);
			if (start < at) {
				at = 0;
				cp = 0;
			}
			cp += s.codePointCount(at, start);
			at = start;
			marks[n++] = cp;
			marks[n++] = cp + s.codePointCount(start, end);
			marks[n++] = back ? 1 : 0;
			marks[n++] = back ? ((BackgroundColorSpan)span).getBackgroundColor() : ((ForegroundColorSpan)span).getForegroundColor();
		}
		ClokeNative.colors(widget, marks, n / 4);
	}

	private void write(String text) {
		if (multi)
			ClokeNative.setText(widget, text);
		else
			native_setText(widget, text);
	}

	private void changed() {
		String now = ClokeNative.text(widget), old = last;
		if (now.equals(old))
			return;
		last = now;
		if (watchers == null)
			return;
		int max = Math.min(now.length(), old.length()), start = 0, end = 0; // gleicher Anfang und gleiches Ende
		while (start < max && now.charAt(start) == old.charAt(start))
			start++;
		while (end < max - start && now.charAt(now.length() - 1 - end) == old.charAt(old.length() - 1 - end))
			end++;
		int before = old.length() - end - start, count = now.length() - end - start;
		Editable text = getText();
		for (TextWatcher w : new ArrayList<>(watchers)) {
			w.beforeTextChanged(old, start, before, count);
			w.onTextChanged(text, start, before, count);
			w.afterTextChanged(text);
		}
	}

	// In einer Ansicht, die waagerecht scrollt, brechen Zeilen nicht um
	@Override
	protected void onMeasure(int widthSpec, int heightSpec) {
		if (multi && MeasureSpec.getMode(widthSpec) != MeasureSpec.EXACTLY)
			ClokeNative.wrap(widget, MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED);
		super.onMeasure(widthSpec, heightSpec);
		if (!multi)
			return;
		boolean line = !ownBackground && MeasureSpec.getMode(heightSpec) != MeasureSpec.EXACTLY; // nicht bei einem Feld über die ganze Seite
		if (line != underline) {
			underline = line;
			restyle();
		}
		if (MeasureSpec.getMode(heightSpec) == MeasureSpec.EXACTLY)
			return;
		int height = Math.max(getMeasuredHeight(), ClokeNative.textHeight(widget, MeasureSpec.getMode(widthSpec) == MeasureSpec.UNSPECIFIED ? -1 : getMeasuredWidth()) + 8);
		setMeasuredDimension(getMeasuredWidth(), resolveSize(height, heightSpec));
	}

	/** Zeilen sind hier Absätze: umbrochene Zeilen zählen nicht einzeln */
	private final class Lines extends BoringLayout {
		private final String s = current();

		Lines(TextPaint paint, int width) {
			super("", paint, width, Layout.Alignment.ALIGN_NORMAL, 1, 0, new BoringLayout.Metrics(), false);
		}

		private int java(int offset) {
			return s.offsetByCodePoints(0, Math.min(offset, s.codePointCount(0, s.length())));
		}

		private long place(int line) {
			return ClokeNative.place(widget, s.codePointCount(0, getLineStart(line)));
		}

		@Override
		public CharSequence getText() {
			return s;
		}

		@Override
		public int getLineCount() {
			return getLineForOffset(s.length()) + 1;
		}

		@Override
		public int getLineForOffset(int offset) {
			int line = 0;
			for (int i = s.indexOf('\n'); i >= 0 && i < offset; i = s.indexOf('\n', i + 1))
				line++;
			return line;
		}

		@Override
		public int getLineStart(int line) {
			int at = 0;
			while (line-- > 0) {
				int i = s.indexOf('\n', at);
				if (i < 0)
					return s.length();
				at = i + 1;
			}
			return at;
		}

		@Override
		public int getLineEnd(int line) {
			return getLineStart(line + 1);
		}

		@Override
		public int getLineForVertical(int y) {
			return getLineForOffset(java(ClokeNative.offsetAt(widget, 0, y)));
		}

		@Override
		public int getOffsetForHorizontal(int line, float x) {
			return java(ClokeNative.offsetAt(widget, (int)x, getLineTop(line) + 1));
		}

		@Override
		public int getLineTop(int line) {
			return (int)(place(line) >> 32);
		}

		@Override
		public int getLineBottom(int line) {
			long p = place(line);
			return (int)(p >> 32) + (int)p;
		}

		@Override
		public int getLineBaseline(int line) {
			long p = place(line);
			return (int)(p >> 32) + (int)p * 4 / 5;
		}
	}

	@Override
	public Layout getLayout() {
		return multi ? new Lines(getPaint(), getWidth()) : super.getLayout();
	}

	@Override
	public Editable getText() {
		if (widget == 0)
			return new SpannableStringBuilder("");
		String s = current();
		if (live == null || !live.toString().equals(s))
			live = new Live(s);
		return live;
	}

	@Override
	public Editable getEditableText() {
		return getText();
	}

	@Override
	public void setText(CharSequence text) {
		write(text == null ? "" : text.toString());
	}

	@Override
	public void setText(CharSequence text, BufferType type) {
		setText(text);
	}

	@Override
	public void append(CharSequence text, int start, int end) {
		String s = current() + text.subSequence(start, end);
		write(s);
		setSelection(s.length());
	}

	@Override
	public int length() {
		return current().length();
	}

	@Override
	public void setTextSize(float sp) {
		setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
	}

	@Override
	public void setTextSize(int unit, float value) {
		size = (int)TypedValue.applyDimension(unit, value, getContext().getResources().getDisplayMetrics());
		restyle();
	}

	@Override
	public void setTypeface(Typeface typeface) {
		mono = typeface == Typeface.MONOSPACE;
		restyle();
	}

	@Override
	public void setTypeface(Typeface typeface, int style) {
		setTypeface(typeface);
	}

	@Override
	public void setTextColor(int c) {
		if (!multi) {
			super.setTextColor(c);
			return;
		}
		color = c;
		hasColor = true;
		restyle();
	}

	@Override
	public void setTextColor(ColorStateList colors) {
		if (!multi)
			super.setTextColor(colors);
		else if (colors != null)
			setTextColor(colors.getDefaultColor());
	}

	private void restyle() {
		if (multi && widget != 0)
			ClokeNative.style(widget, size, mono, color, hasColor, underline);
	}

	@Override
	public void setInputType(int type) {
		if (multi)
			ClokeNative.editable(widget, type != 0);
	}

	@Override
	public void setRawInputType(int type) {
		setInputType(type);
	}

	@Override
	public void addTextChangedListener(TextWatcher watcher) {
		if (!multi) {
			native_addTextChangedListener(widget, watcher);
			return;
		}
		if (watchers == null)
			watchers = new ArrayList<>();
		watchers.add(watcher);
	}

	@Override
	public void removeTextChangedListener(TextWatcher watcher) {
		if (!multi)
			native_removeTextChangedListener(widget, watcher);
		else if (watchers != null)
			watchers.remove(watcher);
	}

	@Override
	public void setOnEditorActionListener(OnEditorActionListener l) {
		if (!multi)
			native_setOnEditorActionListener(widget, l);
	}

	@Override
	public void setCompoundDrawables(Drawable left, Drawable top, Drawable right, Drawable bottom) {}

	@Override
	public void setHint(CharSequence s) {
		hint = s;
		if (multi)
			ClokeNative.hint(widget, s == null ? "" : s.toString());
		else
			native_setHint(widget, s == null ? "" : s.toString());
	}

	@Override
	public CharSequence getHint() {
		return multi ? hint : native_getHint(widget);
	}

	// Auswahl: Java zählt UTF-16-Einheiten, GTK Unicode-Zeichen
	@Override
	public void setSelection(int start, int end) {
		if (!multi)
			return;
		String s = current();
		start = Math.max(0, Math.min(start, s.length()));
		end = Math.max(0, Math.min(end, s.length()));
		ClokeNative.select(widget, s.codePointCount(0, start), s.codePointCount(0, end));
	}

	@Override
	public void setSelection(int at) {
		setSelection(at, at);
	}

	public void extendSelection(int to) {
		setSelection(getSelectionStart(), to);
	}

	public void selectAll() {
		setSelection(0, length());
	}

	@Override
	public int getSelectionStart() {
		return multi ? current().offsetByCodePoints(0, (int)(ClokeNative.selection(widget) >> 32)) : super.getSelectionStart();
	}

	@Override
	public int getSelectionEnd() {
		return multi ? current().offsetByCodePoints(0, (int)ClokeNative.selection(widget)) : super.getSelectionEnd();
	}

	@Override
	public boolean hasSelection() {
		return multi && getSelectionStart() != getSelectionEnd();
	}
}
