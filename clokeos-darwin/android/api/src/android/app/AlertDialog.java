// ClokeOS: ersetzt ATLs AlertDialog. Inhalt aus Android-Ansichten statt fester GTK-Teile, darum gehen eigene Ansichten
// (setView), Listen mit Auswahl und Adapter.
package android.app;

import android.R;
import android.atl.ClokeNative;
import android.atl.ATLLoadedApp;
import android.content.Context;
import android.content.DialogInterface;
import android.content.res.TypedArray;
import android.graphics.drawable.Drawable;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.CompoundButton;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ListAdapter;
import android.widget.ListView;
import android.widget.RadioButton;
import android.widget.ScrollView;
import android.widget.TextView;

public class AlertDialog extends Dialog implements DialogInterface {
	private static final int WRAP = ViewGroup.LayoutParams.WRAP_CONTENT, MATCH = ViewGroup.LayoutParams.MATCH_PARENT;

	private final Button[] buttons = new Button[3];
	private final LinearLayout root, list, buttonRow;
	private final TextView message;
	private final FrameLayout custom;
	private final ScrollView scroll, messageScroll;
	private final View width;
	private final int color;

	public AlertDialog(Context context) {
		this(context, 0);
	}

	public AlertDialog(Context context, int themeResId) {
		super(context, themeResId);
		TypedArray a = context.obtainStyledAttributes(new int[] {R.attr.textColorPrimary});
		color = a.getColor(0, 0xff202020);
		a.recycle();
		root = column(context);
		root.setPadding(dp(20), dp(16), dp(20), dp(4));
		width = new View(context); // Mindestbreite
		root.addView(width, new LinearLayout.LayoutParams(dp(280), 0));
		message = new TextView(context);
		message.setTextSize(15);
		message.setTextColor(color);
		message.setPadding(0, 0, 0, dp(12));
		messageScroll = new ScrollView(context);
		messageScroll.setVisibility(View.GONE);
		messageScroll.addView(message, new FrameLayout.LayoutParams(dp(280), WRAP));
		root.addView(messageScroll, new LinearLayout.LayoutParams(dp(280), WRAP));
		custom = new FrameLayout(context);
		custom.setVisibility(View.GONE);
		root.addView(custom, new LinearLayout.LayoutParams(MATCH, WRAP));
		list = column(context);
		scroll = new ScrollView(context);
		scroll.setVisibility(View.GONE);
		scroll.addView(list, new FrameLayout.LayoutParams(MATCH, WRAP));
		root.addView(scroll, new LinearLayout.LayoutParams(MATCH, WRAP, 1));
		buttonRow = new LinearLayout(context);
		buttonRow.setGravity(Gravity.RIGHT | Gravity.CENTER_VERTICAL);
		buttonRow.setVisibility(View.GONE);
		buttonRow.setBaselineAligned(false);
		buttonRow.setPadding(0, 0, 0, dp(8)); // GTK gibt der Zeile oft ein paar Pixel weniger, als sie gemessen hat
		root.addView(buttonRow, new LinearLayout.LayoutParams(MATCH, WRAP));
		Context themeless = ATLLoadedApp.getSystemApplication().createContext(null, null, 0);
		for (int i : new int[] {2, 1, 0}) { // Neutral, Abbrechen, OK
			buttons[i] = new Button(themeless);
			buttons[i].setVisibility(View.GONE);
			LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(WRAP, dp(34));
			lp.setMargins(dp(8), dp(8), 0, 0);
			buttonRow.addView(buttons[i], lp);
		}
		setContentView(root);
		ClokeNative.followTheme(getWindow().getDecorView(), context);
	}

	private static LinearLayout column(Context context) {
		LinearLayout l = new LinearLayout(context);
		l.setOrientation(LinearLayout.VERTICAL);
		return l;
	}

	private int dp(int v) {
		return (int)(v * getContext().getResources().getDisplayMetrics().density + .5f);
	}

	// der Titel steht in der Fensterleiste
	@Override
	public void setTitle(CharSequence text) {
		super.setTitle(text == null ? "" : text);
	}

	public void setMessage(CharSequence text) {
		message.setText(text == null ? "" : text);
		int length = text == null ? 0 : text.length(), w = dp(length > 90 ? 360 : 280);
		messageScroll.setVisibility(length == 0 ? View.GONE : View.VISIBLE);
		width.getLayoutParams().width = w;
		message.getLayoutParams().width = w;
		// Breite und Höhe fest, weil GTK den Text sonst für eine andere Breite misst; sehr lange Texte scrollen
		messageScroll.getLayoutParams().width = w;
		messageScroll.getLayoutParams().height = length > 500 ? dp(280) : WRAP;
	}

	public void setIcon(int res) {}
	public void setIcon(Drawable icon) {}
	public void setIconAttribute(int attr) {}
	public void setCustomTitle(View view) {}

	public void setView(View view) {
		setView(view, 0, 0, 0, 0);
	}

	public void setView(View view, int left, int top, int right, int bottom) {
		custom.removeAllViews();
		custom.setPadding(left, top, right, bottom);
		custom.setVisibility(view == null ? View.GONE : View.VISIBLE);
		if (view == null)
			return;
		if (view.getParent() instanceof ViewGroup)
			((ViewGroup)view.getParent()).removeView(view);
		custom.addView(view, new FrameLayout.LayoutParams(MATCH, WRAP));
	}

	public void setButton(final int which, CharSequence text, final OnClickListener listener) {
		Button button = getButton(which);
		if (text == null || text.length() == 0) { // Android zeigt einen Knopf ohne Text nicht
			button.setVisibility(View.GONE);
			return;
		}
		button.setText(text);
		button.getLayoutParams().width = text.length() < 9 ? dp(88) : WRAP;
		button.setOnClickListener(new View.OnClickListener() {
			@Override
			public void onClick(View v) {
				if (listener != null)
					listener.onClick(AlertDialog.this, which);
				dismiss();
			}
		});
		button.setVisibility(View.VISIBLE);
		buttonRow.setVisibility(View.VISIBLE);
	}

	public Button getButton(int which) {
		return buttons[-1 - which]; // BUTTON_POSITIVE = -1, BUTTON_NEGATIVE = -2, BUTTON_NEUTRAL = -3
	}

	public ListView getListView() {
		return null;
	}

	private void row(View v, final int index, final OnClickListener listener, final boolean close) {
		v.setPadding(dp(4), dp(10), dp(4), dp(10));
		v.setOnClickListener(new View.OnClickListener() {
			@Override
			public void onClick(View view) {
				if (listener != null)
					listener.onClick(AlertDialog.this, index);
				if (close)
					dismiss();
			}
		});
		list.addView(v, new LinearLayout.LayoutParams(MATCH, WRAP));
	}

	private void setItems(CharSequence[] items, OnClickListener listener) {
		list.removeAllViews();
		scroll.setVisibility(View.VISIBLE);
		for (int i = 0; i < items.length; i++) {
			TextView t = new TextView(getContext());
			t.setText(items[i]);
			t.setTextSize(16);
			t.setTextColor(color);
			row(t, i, listener, true);
		}
	}

	private void setAdapter(ListAdapter adapter, OnClickListener listener) {
		list.removeAllViews();
		scroll.setVisibility(View.VISIBLE);
		for (int i = 0; i < adapter.getCount(); i++)
			row(adapter.getView(i, null, list), i, listener, true);
	}

	private void setChoice(CharSequence[] items, final boolean[] checked, final int single, final OnClickListener one, final OnMultiChoiceClickListener many) {
		list.removeAllViews();
		scroll.setVisibility(View.VISIBLE);
		final CompoundButton[] boxes = new CompoundButton[items.length];
		final boolean[] busy = {false};
		for (int i = 0; i < items.length; i++) {
			final int index = i;
			final CompoundButton b = many != null ? new CheckBox(getContext()) : new RadioButton(getContext());
			boxes[i] = b;
			b.setText(items[i]);
			b.setChecked(many != null ? checked != null && checked[i] : i == single);
			b.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
				@Override
				public void onCheckedChanged(CompoundButton button, boolean on) {
					if (busy[0])
						return;
					if (many != null) {
						if (checked != null)
							checked[index] = on;
						many.onClick(AlertDialog.this, index, on);
						return;
					}
					busy[0] = true;
					for (CompoundButton other : boxes)
						other.setChecked(other == b);
					busy[0] = false;
					if (one != null)
						one.onClick(AlertDialog.this, index);
				}
			});
			LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(MATCH, WRAP);
			lp.setMargins(0, dp(6), 0, dp(6));
			list.addView(b, lp);
		}
	}

	public static class Builder {
		private final AlertDialog dialog;

		public Builder(Context context) {
			this(context, 0);
		}

		public Builder(Context context, int themeResId) {
			dialog = new AlertDialog(context, themeResId);
		}

		public Context getContext() {
			return dialog.getContext();
		}

		private CharSequence text(int res) {
			return getContext().getText(res);
		}

		private CharSequence[] texts(int res) {
			return getContext().getResources().getTextArray(res);
		}

		public Builder setPositiveButton(int res, OnClickListener listener) {
			return setPositiveButton(text(res), listener);
		}

		public Builder setPositiveButton(CharSequence text, OnClickListener listener) {
			dialog.setButton(BUTTON_POSITIVE, text, listener);
			return this;
		}

		public Builder setNegativeButton(int res, OnClickListener listener) {
			return setNegativeButton(text(res), listener);
		}

		public Builder setNegativeButton(CharSequence text, OnClickListener listener) {
			dialog.setButton(BUTTON_NEGATIVE, text, listener);
			return this;
		}

		public Builder setNeutralButton(int res, OnClickListener listener) {
			return setNeutralButton(text(res), listener);
		}

		public Builder setNeutralButton(CharSequence text, OnClickListener listener) {
			dialog.setButton(BUTTON_NEUTRAL, text, listener);
			return this;
		}

		public Builder setTitle(CharSequence title) {
			dialog.setTitle(title);
			return this;
		}

		public Builder setTitle(int res) {
			return setTitle(text(res));
		}

		public Builder setMessage(CharSequence message) {
			dialog.setMessage(message);
			return this;
		}

		public Builder setMessage(int res) {
			return setMessage(text(res));
		}

		public Builder setView(View view) {
			dialog.setView(view);
			return this;
		}

		public Builder setView(int res) {
			return setView(LayoutInflater.from(getContext()).inflate(res, dialog.custom, false));
		}

		public Builder setItems(CharSequence[] items, OnClickListener listener) {
			dialog.setItems(items, listener);
			return this;
		}

		public Builder setItems(int res, OnClickListener listener) {
			return setItems(texts(res), listener);
		}

		public Builder setAdapter(ListAdapter adapter, OnClickListener listener) {
			dialog.setAdapter(adapter, listener);
			return this;
		}

		public Builder setSingleChoiceItems(CharSequence[] items, int checked, OnClickListener listener) {
			dialog.setChoice(items, null, checked, listener, null);
			return this;
		}

		public Builder setSingleChoiceItems(int res, int checked, OnClickListener listener) {
			return setSingleChoiceItems(texts(res), checked, listener);
		}

		public Builder setSingleChoiceItems(ListAdapter adapter, int checked, OnClickListener listener) {
			return setAdapter(adapter, listener);
		}

		public Builder setMultiChoiceItems(CharSequence[] items, boolean[] checked, OnMultiChoiceClickListener listener) {
			dialog.setChoice(items, checked, -1, null, listener != null ? listener : new OnMultiChoiceClickListener() {
				@Override
				public void onClick(DialogInterface d, int which, boolean on) {}
			});
			return this;
		}

		public Builder setMultiChoiceItems(int res, boolean[] checked, OnMultiChoiceClickListener listener) {
			return setMultiChoiceItems(texts(res), checked, listener);
		}

		public Builder setCancelable(boolean cancelable) {
			dialog.setCancelable(cancelable);
			return this;
		}

		public Builder setOnCancelListener(OnCancelListener listener) {
			dialog.setOnCancelListener(listener);
			return this;
		}

		public Builder setOnDismissListener(OnDismissListener listener) {
			dialog.setOnDismissListener(listener);
			return this;
		}

		public Builder setOnKeyListener(OnKeyListener listener) {
			return this;
		}

		public Builder setIcon(int res) {
			return this;
		}

		public Builder setIcon(Drawable icon) {
			return this;
		}

		public Builder setIconAttribute(int attr) {
			return this;
		}

		public Builder setCustomTitle(View view) {
			return this;
		}

		public Builder setInverseBackgroundForced(boolean on) {
			return this;
		}

		public AlertDialog create() {
			return dialog;
		}

		public AlertDialog show() {
			dialog.show();
			return dialog;
		}
	}
}
