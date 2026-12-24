// ClokeOS: Dialog als Fragment; ATL hat die Klasse nicht
package android.app;

import android.content.DialogInterface;
import android.os.Bundle;
import android.view.View;

public class DialogFragment extends Fragment implements DialogInterface.OnCancelListener, DialogInterface.OnDismissListener {
	public static final int STYLE_NORMAL = 0, STYLE_NO_TITLE = 1, STYLE_NO_FRAME = 2, STYLE_NO_INPUT = 3;

	private Dialog dialog;

	public void show(FragmentManager manager, String tag) {
		manager.beginTransaction().add(this, tag);
		start();
	}

	public int show(FragmentTransaction transaction, String tag) {
		transaction.add(this, tag).commit();
		start();
		return 0;
	}

	private void start() {
		onAttach((android.content.Context)activity);
		onCreate(null);
		dialog = onCreateDialog(null);
		View v = onCreateView(activity.getLayoutInflater(), null, null);
		if (v != null) {
			view = v;
			dialog.setContentView(v);
			onViewCreated(v, null);
		}
		onActivityCreated(null);
		dialog.setOnDismissListener(new DialogInterface.OnDismissListener() {
			@Override
			public void onDismiss(DialogInterface d) {
				DialogFragment.this.onDismiss(d);
				activity.fragments.remove(DialogFragment.this);
			}
		});
		dialog.show();
	}

	public Dialog onCreateDialog(Bundle state) {
		return new Dialog(activity);
	}

	public Dialog getDialog() {
		return dialog;
	}

	public void dismiss() {
		if (dialog != null)
			dialog.dismiss();
	}

	public void dismissAllowingStateLoss() {
		dismiss();
	}

	@Override
	public void onCancel(DialogInterface dialog) {}

	@Override
	public void onDismiss(DialogInterface dialog) {}

	public void setCancelable(boolean cancelable) {}

	public boolean isCancelable() {
		return true;
	}

	public void setStyle(int style, int theme) {}
	public void setShowsDialog(boolean shows) {}

	public boolean getShowsDialog() {
		return true;
	}
}
