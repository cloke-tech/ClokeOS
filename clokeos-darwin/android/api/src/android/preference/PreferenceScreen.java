package android.preference;

import android.app.Dialog;
import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;

public final class PreferenceScreen extends PreferenceGroup {
	private LinearLayout rows;

	public PreferenceScreen(Context context, AttributeSet attrs) {
		super(context, attrs);
	}

	/** Die ganze Seite als Ansicht */
	View createPage() {
		rows = new LinearLayout(getContext());
		rows.setOrientation(LinearLayout.VERTICAL);
		addRows(rows);
		ScrollView scroll = new ScrollView(getContext());
		scroll.addView(rows, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
		return scroll;
	}

	@Override
	protected void notifyHierarchyChanged() {
		if (rows != null) {
			rows.removeAllViews();
			addRows(rows);
		}
		super.notifyHierarchyChanged();
	}

	@Override
	protected void onClick() {
		if (getIntent() != null || getFragment() != null || getPreferenceCount() == 0)
			return;
		Dialog dialog = new Dialog(getContext());
		dialog.setTitle(getTitle());
		dialog.setContentView(createPage());
		dialog.show();
	}

	public Dialog getDialog() {
		return null;
	}
}
