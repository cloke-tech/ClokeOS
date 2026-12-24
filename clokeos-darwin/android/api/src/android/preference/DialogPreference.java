package android.preference;

import android.R;
import android.app.AlertDialog;
import android.app.Dialog;
import android.content.Context;
import android.content.DialogInterface;
import android.content.res.TypedArray;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.util.AttributeSet;
import android.view.LayoutInflater;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.TextView;

public abstract class DialogPreference extends Preference implements DialogInterface.OnClickListener, DialogInterface.OnDismissListener {
	private CharSequence dialogTitle, dialogMessage, positive, negative;
	private Drawable dialogIcon;
	private int dialogLayout, clicked;
	private AlertDialog dialog;

	public DialogPreference(Context context) {
		this(context, null);
	}

	public DialogPreference(Context context, AttributeSet attrs) {
		this(context, attrs, 0);
	}

	public DialogPreference(Context context, AttributeSet attrs, int defStyleAttr) {
		this(context, attrs, defStyleAttr, 0);
	}

	public DialogPreference(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
		super(context, attrs, defStyleAttr, defStyleRes);
		positive = context.getText(R.string.ok);
		negative = context.getText(R.string.cancel);
		if (attrs == null)
			return;
		TypedArray a = context.obtainStyledAttributes(attrs, R.styleable.DialogPreference, 0, 0);
		dialogTitle = a.getText(R.styleable.DialogPreference_dialogTitle);
		dialogMessage = a.getText(R.styleable.DialogPreference_dialogMessage);
		dialogLayout = a.getResourceId(R.styleable.DialogPreference_dialogLayout, 0);
		if (a.hasValue(R.styleable.DialogPreference_positiveButtonText))
			positive = a.getText(R.styleable.DialogPreference_positiveButtonText);
		if (a.hasValue(R.styleable.DialogPreference_negativeButtonText))
			negative = a.getText(R.styleable.DialogPreference_negativeButtonText);
		a.recycle();
	}

	protected void onPrepareDialogBuilder(AlertDialog.Builder builder) {}

	protected View onCreateDialogView() {
		return dialogLayout != 0 ? LayoutInflater.from(getContext()).inflate(dialogLayout, new FrameLayout(getContext()), false) : null;
	}

	protected void onBindDialogView(View view) {
		View m = view.findViewById(R.id.message);
		if (m instanceof TextView && dialogMessage != null)
			((TextView)m).setText(dialogMessage);
	}

	protected void onDialogClosed(boolean ok) {}

	@Override
	protected void onClick() {
		if (dialog == null || !dialog.isShowing())
			showDialog(null);
	}

	protected void showDialog(Bundle state) {
		clicked = DialogInterface.BUTTON_NEGATIVE;
		AlertDialog.Builder b = new AlertDialog.Builder(getContext());
		b.setTitle(getDialogTitle()).setPositiveButton(positive, this).setNegativeButton(negative, this);
		View v = onCreateDialogView();
		if (v != null) {
			onBindDialogView(v);
			b.setView(v);
		} else {
			b.setMessage(dialogMessage);
		}
		onPrepareDialogBuilder(b);
		dialog = b.create();
		dialog.setOnDismissListener(this);
		dialog.show();
	}

	@Override
	public void onClick(DialogInterface d, int which) {
		clicked = which;
	}

	@Override
	public void onDismiss(DialogInterface d) {
		dialog = null;
		onDialogClosed(clicked == DialogInterface.BUTTON_POSITIVE);
	}

	public Dialog getDialog() {
		return dialog;
	}

	public void setDialogTitle(CharSequence s) {
		dialogTitle = s;
	}

	public void setDialogTitle(int res) {
		setDialogTitle(getContext().getText(res));
	}

	public CharSequence getDialogTitle() {
		return dialogTitle != null ? dialogTitle : getTitle();
	}

	public void setDialogMessage(CharSequence s) {
		dialogMessage = s;
	}

	public void setDialogMessage(int res) {
		setDialogMessage(getContext().getText(res));
	}

	public CharSequence getDialogMessage() {
		return dialogMessage;
	}

	public void setDialogIcon(Drawable d) {
		dialogIcon = d;
	}

	public void setDialogIcon(int res) {}

	public Drawable getDialogIcon() {
		return dialogIcon;
	}

	public void setPositiveButtonText(CharSequence s) {
		positive = s;
	}

	public void setPositiveButtonText(int res) {
		positive = getContext().getText(res);
	}

	public CharSequence getPositiveButtonText() {
		return positive;
	}

	public void setNegativeButtonText(CharSequence s) {
		negative = s;
	}

	public void setNegativeButtonText(int res) {
		negative = getContext().getText(res);
	}

	public CharSequence getNegativeButtonText() {
		return negative;
	}

	public void setDialogLayoutResource(int res) {
		dialogLayout = res;
	}

	public int getDialogLayoutResource() {
		return dialogLayout;
	}
}
