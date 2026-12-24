// ClokeOS: fehlt in ATL
package android.util;

import java.util.Objects;

public final class Range<T extends Comparable<? super T>> {
	private final T lower, upper;

	public Range(T lower, T upper) {
		this.lower = Objects.requireNonNull(lower);
		this.upper = Objects.requireNonNull(upper);
		if (lower.compareTo(upper) > 0)
			throw new IllegalArgumentException("lower must be less than or equal to upper");
	}

	public static <T extends Comparable<? super T>> Range<T> create(T lower, T upper) {
		return new Range<>(lower, upper);
	}

	public T getLower() {
		return lower;
	}

	public T getUpper() {
		return upper;
	}

	public boolean contains(T value) {
		return value.compareTo(lower) >= 0 && value.compareTo(upper) <= 0;
	}

	public boolean contains(Range<T> range) {
		return range.lower.compareTo(lower) >= 0 && range.upper.compareTo(upper) <= 0;
	}

	public T clamp(T value) {
		return value.compareTo(lower) < 0 ? lower : value.compareTo(upper) > 0 ? upper : value;
	}

	public Range<T> intersect(Range<T> range) {
		return new Range<>(range.lower.compareTo(lower) > 0 ? range.lower : lower, range.upper.compareTo(upper) < 0 ? range.upper : upper);
	}

	public Range<T> extend(Range<T> range) {
		return new Range<>(range.lower.compareTo(lower) < 0 ? range.lower : lower, range.upper.compareTo(upper) > 0 ? range.upper : upper);
	}

	@Override
	public boolean equals(Object o) {
		return o instanceof Range && lower.equals(((Range<?>)o).lower) && upper.equals(((Range<?>)o).upper);
	}

	@Override
	public int hashCode() {
		return Objects.hash(lower, upper);
	}

	@Override
	public String toString() {
		return "[" + lower + ", " + upper + "]";
	}
}
