package app.memowe.notifications;

import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.TimeZone;

public final class AnniversaryDateCheck {
    private static void check(String iso, boolean annual, String start, String expected, String zone) {
        ZoneId tz = ZoneId.of(zone);
        long now = LocalDateTime.parse(start).atZone(tz).toInstant().toEpochMilli();
        long wanted = expected == null ? -1 : LocalDateTime.parse(expected).atZone(tz).toInstant().toEpochMilli();
        long actual = AnniversaryDate.next(iso, annual, now, TimeZone.getTimeZone(tz));
        if (actual != wanted) throw new AssertionError(iso + " from " + start + ": " + actual);
    }

    public static void main(String[] args) {
        check("2024-02-29", true, "2028-02-29T09:00", "2032-02-29T09:00", "Asia/Shanghai");
        check("2096-02-29", true, "2099-05-01T12:00", "2104-02-29T09:00", "UTC");
        check("2028-01-01", true, "2026-12-31T18:00", "2028-01-01T09:00", "Asia/Shanghai");
        check("2026-12-03", false, "2026-12-04T00:00", null, "UTC");
        check("2027-02-29", true, "2026-12-04T00:00", null, "UTC");
        check("2027-03-14", false, "2027-03-13T10:00", "2027-03-14T09:00", "America/New_York");
        System.out.println("Android anniversary calendar cases passed");
    }
}
