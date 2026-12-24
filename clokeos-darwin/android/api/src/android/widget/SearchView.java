// ClokeOS: Suchfeld für die Aktionsleiste; ATL hat keines
package android.widget;

import android.app.SearchableInfo;
import android.atl.ClokeNative;
import android.content.Context;
import android.text.Editable;
import android.text.TextWatcher;
import android.util.AttributeSet;
import android.view.KeyEvent;
import android.view.View;

public class SearchView extends LinearLayout {
	public interface OnQueryTextListener {
		boolean onQueryTextSubmit(String query);
		boolean onQueryTextChange(String text);
	}

	public interface OnCloseListener {
		boolean onClose();
	}

	public interface OnSuggestionListener {
		boolean onSuggestionSelect(int position);
		boolean onSuggestionClick(int position);
	}

	private final EditText field;
	private OnQueryTextListener listener;

	public SearchView(Context context) {
		this(context, null);
	}

	public SearchView(Context context, AttributeSet attrs) {
		super(context, attrs);
		field = new EditText(context);
		field.setHint(context.getText(android.R.string.search_go));
		field.addTextChangedListener(new TextWatcher() {
			@Override
			public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
			@Override
			public void onTextChanged(CharSequence s, int start, int before, int count) {}
			@Override
			public void afterTextChanged(Editable s) {
				if (listener != null)
					listener.onQueryTextChange(s.toString());
			}
		});
		field.setOnEditorActionListener(new TextView.OnEditorActionListener() {
			@Override
			public boolean onEditorAction(TextView v, int action, KeyEvent event) {
				return listener != null && listener.onQueryTextSubmit(field.getText().toString());
			}
		});
		addView(field, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
	}

	/** in der Aktionsleiste aufgeklappt: Farbe der Leiste, Eingabe geht ins Feld */
	void open(int color, int margin) {
		field.setTextColor(color);
		setPadding(margin, 0, 0, 0);
		post(new Runnable() {
			@Override
			public void run() {
				if (ClokeNative.available())
					ClokeNative.focus(field.widget);
			}
		});
	}

	public void setOnQueryTextListener(OnQueryTextListener listener) {
		this.listener = listener;
	}

	public void setQuery(CharSequence query, boolean submit) {
		field.setText(query);
		if (submit && listener != null)
			listener.onQueryTextSubmit(String.valueOf(query));
	}

	public CharSequence getQuery() {
		return field.getText();
	}

	public void setQueryHint(CharSequence hint) {
		field.setHint(hint);
	}

	public boolean isIconified() {
		return false;
	}

	public void setIconified(boolean iconified) {}
	public void setIconifiedByDefault(boolean iconified) {}
	public void onActionViewExpanded() {}
	public void onActionViewCollapsed() {}
	public void setOnCloseListener(OnCloseListener l) {}
	public void setOnSearchClickListener(View.OnClickListener l) {}
	public void setOnQueryTextFocusChangeListener(View.OnFocusChangeListener l) {}
	public void setOnSuggestionListener(OnSuggestionListener l) {}
	public void setSearchableInfo(SearchableInfo info) {}
	public void setSubmitButtonEnabled(boolean enabled) {}
	public void setQueryRefinementEnabled(boolean enabled) {}
	public void setMaxWidth(int width) {}
	public void setImeOptions(int options) {}
	public void setInputType(int type) {}
}
