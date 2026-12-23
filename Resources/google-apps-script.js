// Wall Dashboard calendar feed (Google Apps Script).
// Returns events from every calendar ticked in Google Calendar's sidebar, family and shared ones included.
// Read-only. Only answers requests that carry the private key below.
const KEY = '__KEY__';

// Google Calendar's event colors (when an event has its own color)
const EVENT_COLORS = { '1': '#7986cb', '2': '#33b679', '3': '#8e24aa', '4': '#e67c73', '5': '#f6bf26', '6': '#f4511e',
  '7': '#039be5', '8': '#616161', '9': '#3f51b5', '10': '#0b8043', '11': '#d50000' };

function doGet(e) {
  if (!e || !e.parameter || e.parameter.key !== KEY) return json({ error: 'bad key' });
  const now = new Date();
  const from = new Date(now.getFullYear(), now.getMonth(), 0);      // last day of previous month
  const to = new Date(now.getFullYear(), now.getMonth() + 1, 8);    // a week into next month
  const tz = Session.getScriptTimeZone();
  const day = d => Utilities.formatDate(d, tz, 'yyyy-MM-dd');
  const events = [], calendars = [], failed = [];

  for (const cal of CalendarApp.getAllCalendars()) {
    let shown = false;
    try { shown = cal.isSelected() && !cal.isHidden(); } catch (err) { /* skip */ }
    if (!shown) continue;
    const name = cal.getName();
    calendars.push(name);
    try {
      const color = cal.getColor();
      for (const ev of cal.getEvents(from, to)) {
        try { if (ev.getMyStatus() === CalendarApp.GuestStatus.NO) continue; } catch (err) { /* not a guest */ }
        try { if (String(ev.getEventType()) === 'WORKING_LOCATION') continue; } catch (err) { /* older event */ }
        const all = ev.isAllDayEvent();
        events.push({
          n: ev.getTitle() || 'Busy',
          s: all ? day(ev.getAllDayStartDate()) : ev.getStartTime().toISOString(),
          e: all ? day(ev.getAllDayEndDate()) : ev.getEndTime().toISOString(),
          a: all,
          c: EVENT_COLORS[ev.getColor()] || color || null
        });
      }
    } catch (err) { failed.push(name); }
  }
  return json({ events, calendars, failed, error: null });
}

function json(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}

// Optional: run this once from the editor to see what the dashboard will get.
function test() {
  Logger.log(doGet({ parameter: { key: KEY } }).getContent().slice(0, 2000));
}
