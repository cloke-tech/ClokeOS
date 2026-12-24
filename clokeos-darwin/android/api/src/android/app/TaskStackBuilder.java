// ClokeOS: ATL kennt keine Aufgabenstapel; gestartet wird darum immer die oberste Activity
package android.app;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import java.util.ArrayList;
import java.util.List;

public class TaskStackBuilder {
	private final Context context;
	private final List<Intent> intents = new ArrayList<>();

	private TaskStackBuilder(Context context) {
		this.context = context;
	}

	public static TaskStackBuilder create(Context context) {
		return new TaskStackBuilder(context);
	}

	public TaskStackBuilder addNextIntent(Intent intent) {
		intents.add(intent);
		return this;
	}

	public TaskStackBuilder addNextIntentWithParentStack(Intent intent) {
		return addNextIntent(intent);
	}

	public TaskStackBuilder addParentStack(Activity activity) {
		return this;
	}

	public TaskStackBuilder addParentStack(Class<?> activity) {
		return this;
	}

	public TaskStackBuilder addParentStack(ComponentName activity) {
		return this;
	}

	public int getIntentCount() {
		return intents.size();
	}

	public Intent editIntentAt(int index) {
		return intents.get(index);
	}

	public Intent[] getIntents() {
		return intents.toArray(new Intent[0]);
	}

	private Intent top() {
		if (intents.isEmpty())
			throw new IllegalStateException("No intents added to TaskStackBuilder");
		return intents.get(intents.size() - 1);
	}

	public void startActivities() {
		context.startActivity(top());
	}

	public void startActivities(Bundle options) {
		startActivities();
	}

	public PendingIntent getPendingIntent(int requestCode, int flags) {
		return PendingIntent.getActivity(context, requestCode, top(), flags);
	}

	public PendingIntent getPendingIntent(int requestCode, int flags, Bundle options) {
		return getPendingIntent(requestCode, flags);
	}
}
