package android.print;

public final class PrintJob {
	public boolean isCancelled() {
		return true;
	}

	public boolean isCompleted() {
		return false;
	}

	public boolean isFailed() {
		return false;
	}

	public void cancel() {}
}
