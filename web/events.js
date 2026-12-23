/* Wall Dashboard: turns Google Calendar iCal feeds into a flat, sorted list of event occurrences.
   Needs ical.js (vendor/ical.min.js) loaded first. Works in the browser and in Node for testing. */
(function (root) {
  function decode(b64) {
    const bin = atob(b64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return new TextDecoder().decode(bytes);
  }

  // feeds: array of base64-encoded .ics files. Returns occurrences overlapping [from, to).
  function expand(feeds, from, to) {
    const ICAL = root.ICAL;
    const out = [];

    const add = (item, sd, ed) => {
      const status = String(item.component.getFirstPropertyValue('status') || '').toUpperCase();
      if (status === 'CANCELLED') return;
      const start = sd.toJSDate();
      let end = ed ? ed.toJSDate() : new Date(start);
      if (sd.isDate && end <= start) end = new Date(start.getTime() + 864e5);
      if (start >= to || (end <= from && start < from)) return;
      out.push({ n: String(item.summary || 'Busy').trim(), start, end, allDay: !!sd.isDate });
    };

    for (const b64 of feeds || []) {
      let comp;
      try { comp = new ICAL.Component(ICAL.parse(decode(b64))); }
      catch (e) { console.warn('A calendar feed could not be read', e); continue; }

      for (const tz of comp.getAllSubcomponents('vtimezone')) {
        try { ICAL.TimezoneService.register(tz); } catch (e) { /* already known */ }
      }

      // Group each recurring series with its moved or edited occurrences.
      const groups = new Map();
      for (const ve of comp.getAllSubcomponents('vevent')) {
        const uid = ve.getFirstPropertyValue('uid') || Symbol('no-uid');
        if (!groups.has(uid)) groups.set(uid, { master: null, ex: [] });
        const g = groups.get(uid);
        if (ve.hasProperty('recurrence-id')) g.ex.push(ve); else g.master = ve;
      }

      for (const { master, ex } of groups.values()) {
        try {
          if (!master) {
            for (const e of ex) { const ev = new ICAL.Event(e); add(ev, ev.startDate, ev.endDate); }
            continue;
          }
          const ev = new ICAL.Event(master, { exceptions: ex, strictExceptions: false });
          if (!ev.isRecurring()) { add(ev, ev.startDate, ev.endDate); continue; }
          const it = ev.iterator();
          for (let t, i = 0; (t = it.next()) && i < 50000; i++) {
            const d = ev.getOccurrenceDetails(t);
            if (d.startDate.toJSDate() >= to) break;
            add(d.item, d.startDate, d.endDate);
          }
        } catch (e) { console.warn('Skipped an event that could not be read', e); }
      }
    }
    return out.sort((a, b) => (b.allDay - a.allDay) || (a.start - b.start));
  }

  root.WallEvents = { decode, expand };
})(typeof window !== 'undefined' ? window : globalThis);
