**Subject:** Data Engineer take-home: three questions on the sample data

Hi [name],

Thanks again for the task. I'm enjoying working through it.

While profiling the two batches I found a few things I'd rather check with you than guess. None of them is blocking me. I've gone ahead with the assumption described under each one and documented it, so a short "yes, that's fine" or a correction is all I need.

**1. Order BRANDA 10007 has two finance types**
In batch 1, `order_attributes` has two `finance_type` rows for this order, `cash` and `hp`, and no timestamp to tell which is current.
- *What I've done:* I've taken the later row in the file (`hp`), flagged the order as having a conflict, and logged it in an audit table.
- *Question:* Which value is correct? And can an order legitimately have more than one finance type in the source?

**2. BRANDB timestamps always show +01:00**
The BRANDB data looks Dutch (.nl emails, Dutch postcodes, EUR), but every timestamp carries `+01:00`, including summer ones (e.g. a customer updated on 5 July), where Amsterdam would be +02:00.
- *What I've done:* I've trusted the timestamps as written, i.e. as true UTC+1 times. In the sample only customer timestamps fall in summer, so orders and status history aren't affected.
- *Question:* Is that right, or are these Amsterdam clock times with a fixed, incorrect offset? If it's the latter, summer times would be an hour out.

**3. Order attributes (quick yes/no)**
In both batches, attributes only ever arrive in the same batch as the order's `created` event. Orders that change later come without them.
- *What I've done:* I've assumed attributes are set once, when the order is created, and that a later batch without them means "unchanged".
- *Question:* Is that how the source works, or can attributes change (or be removed) after creation?

Happy to jump on a quick call if that's easier.

Best regards,
Sherif

---

## Reply from RockarTech (2026-11-26)

> 1. Order BRANDA 10007 finance type. We can't tell from the extract which value is correct. In the source, an order should only have one finance type, so this is a data quality issue rather than a valid state. Flagging and logging is a very reasonable approach. One thing to bear in mind is that row order in the extract files isn't guaranteed, so "later in the file" doesn't mean "more recent". How you show the value in the meantime is your choice.
> 2. BRANDB timestamps. Please trust the offsets as written and treat them as correct UTC+1 times. Your current approach is fine.
> 3. Order attributes. Attributes can change after an order is created, but it's rare. When they do, the changed rows come through in the next batch. An order with no attribute rows in a batch means nothing changed, so your assumption holds.

**What changed:** 1 → D8 (every attribute, hold back and keep the earlier value). 2 → no change. 3 → D13 reworded, and the reload bug D26 fixed.
