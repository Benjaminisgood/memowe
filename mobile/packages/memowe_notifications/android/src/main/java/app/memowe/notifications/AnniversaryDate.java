package app.memowe.notifications;

import java.util.Calendar;
import java.util.GregorianCalendar;
import java.util.Locale;
import java.util.TimeZone;

final class AnniversaryDate {
    // Return the next local 09:00 occurrence strictly after now, honoring the original year.
    static long next(String iso, boolean annual, long now, TimeZone zone) {
        if (iso == null || !iso.matches("[0-9]{4}-[0-9]{2}-[0-9]{2}")) return -1;
        int first = Integer.parseInt(iso.substring(0, 4));
        int month = Integer.parseInt(iso.substring(5, 7)) - 1;
        int day = Integer.parseInt(iso.substring(8));
        if (first < 1 || timestamp(first, month, day, zone) == Long.MIN_VALUE) return -1;
        Calendar clock = new GregorianCalendar(zone, Locale.ROOT);
        clock.setTimeInMillis(now);
        int year = annual ? Math.max(first, clock.get(Calendar.YEAR)) : first;
        int end = annual ? Math.min(9999, year + 8) : year;
        for (; year <= end; year++) {
            long candidate = timestamp(year, month, day, zone);
            if (candidate > now) return candidate;
        }
        return -1;
    }

    private static long timestamp(int year, int month, int day, TimeZone zone) {
        GregorianCalendar candidate = new GregorianCalendar(zone, Locale.ROOT);
        candidate.clear();
        candidate.setLenient(false);
        candidate.set(year, month, day, 9, 0, 0);
        try { return candidate.getTimeInMillis(); }
        catch (IllegalArgumentException invalidDay) { return Long.MIN_VALUE; }
    }
}
