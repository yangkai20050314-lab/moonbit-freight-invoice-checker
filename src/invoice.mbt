///|
const MIN_INT64 : Int64 = -9_223_372_036_854_775_808L

///|
/// Trim ASCII spaces/tabs/CR/LF while preserving exact characters (including leading zeros).
fn trim_exact(s : String) -> String {
  let chars = s.to_array()
  let len = chars.length()
  let mut start = 0
  while start < len {
    let c = chars[start]
    if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
      start += 1
    } else {
      break
    }
  }
  let mut end = len
  while end > start {
    let c = chars[end - 1]
    if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
      end -= 1
    } else {
      break
    }
  }
  let buf = StringBuilder()
  let mut i = start
  while i < end {
    buf.write_char(chars[i])
    i += 1
  }
  buf.to_string()
}

///|
/// Normalize ISO 4217 3-letter currency code (ASCII uppercase).
fn validate_currency(raw : String) -> Result[String, IssueCode] {
  let trimmed = trim_exact(raw)
  if trimmed == "" {
    return Err(MissingCurrency)
  }
  let chars = trimmed.to_array()
  if chars.length() != 3 {
    return Err(InvalidCurrency)
  }
  let buf = StringBuilder()
  for c in chars {
    let code = c.to_int()
    if code >= 65 && code <= 90 {
      buf.write_char(c)
    } else if code >= 97 && code <= 122 {
      buf.write_char(Int32::unsafe_to_char(code - 32))
    } else {
      return Err(InvalidCurrency)
    }
  }
  Ok(buf.to_string())
}

///|
/// Signed Int64 addition with overflow check.
fn safe_add_signed(a : Int64, b : Int64) -> Int64? {
  if b > 0L && a > MAX_INT64 - b {
    return None
  }
  if b < 0L && a < MIN_INT64 - b {
    return None
  }
  Some(a + b)
}

///|
/// Signed Int64 subtraction (a - b) with overflow check.
fn safe_sub_signed(a : Int64, b : Int64) -> Int64? {
  if b < 0L && a > MAX_INT64 + b {
    return None
  }
  if b > 0L && a < MIN_INT64 + b {
    return None
  }
  Some(a - b)
}

///|
fn compare_opt_int64(a : Int64?, b : Int64?) -> Int32 {
  match (a, b) {
    (None, None) => 0
    (None, Some(_)) => -1
    (Some(_), None) => 1
    (Some(x), Some(y)) => x.compare(y)
  }
}

///|
/// Deterministic comparator for ChargeLineInput so conflict quarantine and output
/// ordering are strictly invariant under any input row permutation.
fn compare_charge_line(a : ChargeLineInput, b : ChargeLineInput) -> Int32 {
  let c1 = compare_lex(a.invoice_id, b.invoice_id)
  if c1 != 0 {
    return c1
  }
  let c2 = compare_lex(a.line_key, b.line_key)
  if c2 != 0 {
    return c2
  }
  let c3 = compare_opt_int64(a.amount_cents, b.amount_cents)
  if c3 != 0 {
    return c3
  }
  let c4 = compare_lex(a.currency, b.currency)
  if c4 != 0 {
    return c4
  }
  let c5 = compare_lex(a.charge_type, b.charge_type)
  if c5 != 0 {
    return c5
  }
  let c6 = compare_lex(a.raw_amount, b.raw_amount)
  if c6 != 0 {
    return c6
  }
  a.source_row.compare(b.source_row)
}

///|
/// Reconcile carrier invoice headers and charge detail lines.
/// - Leading-zero IDs ("001" vs "1") are strictly isolated as exact strings.
/// - Negative credits/rebates are summed accurately in integer cents.
/// - Exact duplicate rows sharing (invoice_id, line_key, charge_type, currency, amount_cents)
///   are counted once with dropped source rows recorded.
/// - Any conflicting values under the same (invoice_id, line_key) quarantine the entire group
///   and block the invoice (never picking one row silently).
/// - Missing fields, unparseable amounts, missing currency, or mixed currencies block
///   the affected invoice without silently filling zero or auto-converting FX.
/// - Uncontested accepted line subtotal is reported in `uncontested_sum_cents` only when
///   all accepted lines share one valid currency; when status is Blocked, `detail_sum_cents`
///   and `variance_cents` remain None so partial sums are never mistaken for verified totals.
pub fn audit_invoices(
  headers : Array[InvoiceHeaderInput],
  lines : Array[ChargeLineInput],
) -> (Array[InvoiceAuditReport], Array[AuditIssue]) {
  let global_issues : Array[AuditIssue] = []
  let header_map : Map[String, Array[InvoiceHeaderInput]] = Map([])
  let line_map : Map[String, Array[ChargeLineInput]] = Map([])
  let id_seen : Map[String, Bool] = Map([])
  let all_invoice_ids : Array[String] = []

  for h in headers {
    let iid = trim_exact(h.invoice_id)
    if iid == "" {
      global_issues.push({
        code: MissingInvoiceId,
        entity_id: "HEADER",
        source_rows: [h.source_row],
        detail: "Invoice header row is missing invoice_id",
      })
      continue
    }
    let norm_h : InvoiceHeaderInput = {
      source_row: h.source_row,
      invoice_id: iid,
      shipment_id: trim_exact(h.shipment_id),
      currency: trim_exact(h.currency),
      stated_total_cents: h.stated_total_cents,
      raw_total: trim_exact(h.raw_total),
    }
    match header_map.get(iid) {
      Some(arr) => arr.push(norm_h)
      None => header_map.set(iid, [norm_h])
    }
    if !id_seen.contains(iid) {
      id_seen.set(iid, true)
      all_invoice_ids.push(iid)
    }
  }

  for l in lines {
    let iid = trim_exact(l.invoice_id)
    if iid == "" {
      global_issues.push({
        code: MissingInvoiceId,
        entity_id: "CHARGE_LINE",
        source_rows: [l.source_row],
        detail: "Charge line row is missing invoice_id",
      })
      continue
    }
    let norm_l : ChargeLineInput = {
      source_row: l.source_row,
      invoice_id: iid,
      line_key: trim_exact(l.line_key),
      charge_type: trim_exact(l.charge_type),
      currency: trim_exact(l.currency),
      amount_cents: l.amount_cents,
      raw_amount: trim_exact(l.raw_amount),
    }
    match line_map.get(iid) {
      Some(arr) => arr.push(norm_l)
      None => line_map.set(iid, [norm_l])
    }
    if !id_seen.contains(iid) {
      id_seen.set(iid, true)
      all_invoice_ids.push(iid)
    }
  }

  all_invoice_ids.sort_by(compare_lex)
  global_issues.sort_by(fn(a, b) {
    let c = compare_lex(a.detail, b.detail)
    if c != 0 {
      c
    } else if a.source_rows.length() > 0 && b.source_rows.length() > 0 {
      a.source_rows[0].compare(b.source_rows[0])
    } else {
      a.source_rows.length().compare(b.source_rows.length())
    }
  })

  let reports : Array[InvoiceAuditReport] = []

  for iid in all_invoice_ids {
    let issues : Array[AuditIssue] = []
    let accepted_lines : Array[AcceptedChargeLine] = []
    let exact_duplicates : Array[DuplicateRecord] = []
    let conflict_groups : Array[ConflictGroup] = []

    // 1. Validate invoice header(s)
    let hdrs = match header_map.get(iid) {
      Some(arr) => arr.copy()
      None => []
    }
    hdrs.sort_by(fn(a, b) { a.source_row.compare(b.source_row) })

    let mut shipment_id = ""
    let mut header_currency = ""
    let mut stated_total_opt : Int64? = None

    if hdrs.length() == 0 {
      issues.push({
        code: MissingInvoiceHeader,
        entity_id: iid,
        source_rows: [],
        detail: "No invoice header found for invoice '" + iid + "'",
      })
    } else {
      let first = hdrs[0]
      shipment_id = first.shipment_id
      let first_cur = match validate_currency(first.currency) {
        Ok(c) => c
        Err(_) => first.currency
      }
      let mut header_conflict = false
      let hdr_rows : Array[Int32] = []
      for h in hdrs {
        hdr_rows.push(h.source_row)
        let h_cur = match validate_currency(h.currency) {
          Ok(c) => c
          Err(_) => h.currency
        }
        if h.shipment_id != first.shipment_id ||
          h_cur != first_cur ||
          h.stated_total_cents != first.stated_total_cents {
          header_conflict = true
        }
      }
      if header_conflict {
        issues.push({
          code: DuplicateInvoiceHeaderConflict,
          entity_id: iid,
          source_rows: hdr_rows,
          detail: "Conflicting duplicate invoice headers for invoice '" +
          iid +
          "'",
        })
      } else {
        match validate_currency(first.currency) {
          Ok(c) => header_currency = c
          Err(code) =>
            issues.push({
              code,
              entity_id: iid,
              source_rows: [first.source_row],
              detail: "Invalid or missing header currency: '" +
              first.currency +
              "'",
            })
        }
        match first.stated_total_cents {
          Some(v) => stated_total_opt = Some(v)
          None => {
            let code = if first.raw_total == "" {
              MissingAmount
            } else {
              InvalidAmount
            }
            issues.push({
              code,
              entity_id: iid,
              source_rows: [first.source_row],
              detail: "Invalid or missing invoice stated total: '" +
              first.raw_total +
              "'",
            })
          }
        }
      }
    }

    // 2. Inspect all charge lines belonging to this invoice
    let raw_lines = match line_map.get(iid) {
      Some(arr) => arr.copy()
      None => []
    }
    raw_lines.sort_by(compare_charge_line)

    if raw_lines.length() == 0 {
      let hdr_source_rows : Array[Int32] = []
      for h in hdrs {
        hdr_source_rows.push(h.source_row)
      }
      issues.push({
        code: MissingChargeLines,
        entity_id: iid,
        source_rows: hdr_source_rows,
        detail: "Invoice '" +
        iid +
        "' has no charge detail lines; refusing to reconcile an empty invoice",
      })
    }

    let line_currencies : Map[String, Bool] = Map([])
    let line_currency_list : Array[String] = []
    let all_line_rows : Array[Int32] = []
    let by_key : Map[String, Array[ChargeLineInput]] = Map([])
    let key_list : Array[String] = []
    let mut has_currency_error = false

    for l in raw_lines {
      all_line_rows.push(l.source_row)

      let norm_cur = match validate_currency(l.currency) {
        Ok(c) => {
          if !line_currencies.contains(c) {
            line_currencies.set(c, true)
            line_currency_list.push(c)
          }
          c
        }
        Err(code) => {
          has_currency_error = true
          issues.push({
            code,
            entity_id: iid,
            source_rows: [l.source_row],
            detail: "Invalid or missing currency on line '" +
            l.line_key +
            "': '" +
            l.currency +
            "'",
          })
          l.currency
        }
      }

      match l.amount_cents {
        Some(_) => ()
        None => {
          let code = if l.raw_amount == "" {
            MissingAmount
          } else {
            InvalidAmount
          }
          issues.push({
            code,
            entity_id: iid,
            source_rows: [l.source_row],
            detail: "Invalid or missing charge amount on line '" +
            l.line_key +
            "': '" +
            l.raw_amount +
            "'",
          })
        }
      }

      if l.line_key == "" {
        issues.push({
          code: MissingLineKey,
          entity_id: iid,
          source_rows: [l.source_row],
          detail: "Charge line is missing line_key for invoice '" + iid + "'",
        })
        continue
      }

      let normalized_entry : ChargeLineInput = {
        source_row: l.source_row,
        invoice_id: l.invoice_id,
        line_key: l.line_key,
        charge_type: l.charge_type,
        currency: norm_cur,
        amount_cents: l.amount_cents,
        raw_amount: l.raw_amount,
      }
      match by_key.get(l.line_key) {
        Some(arr) => arr.push(normalized_entry)
        None => {
          by_key.set(l.line_key, [normalized_entry])
          key_list.push(l.line_key)
        }
      }
    }

    // 3. Check mixed currencies across lines & mismatch against header currency
    line_currency_list.sort_by(compare_lex)
    all_line_rows.sort()
    if line_currency_list.length() > 1 {
      has_currency_error = true
      let joined = StringBuilder()
      let mut idx = 0
      for c in line_currency_list {
        if idx > 0 {
          joined.write_string(", ")
        }
        joined.write_string(c)
        idx += 1
      }
      issues.push({
        code: MixedCurrency,
        entity_id: iid,
        source_rows: all_line_rows,
        detail: "Mixed currencies detected within invoice '" +
        iid +
        "': [" +
        joined.to_string() +
        "]; automatic FX conversion is forbidden",
      })
    } else if line_currency_list.length() == 1 &&
      header_currency != "" &&
      line_currency_list[0] != header_currency {
      has_currency_error = true
      issues.push({
        code: CurrencyMismatch,
        entity_id: iid,
        source_rows: all_line_rows,
        detail: "Line currency '" +
        line_currency_list[0] +
        "' does not match header currency '" +
        header_currency +
        "' for invoice '" +
        iid +
        "'",
      })
    }

    // 4. Permutation-invariant deduplication and full-group conflict quarantine
    key_list.sort_by(compare_lex)
    for lk in key_list {
      let group = match by_key.get(lk) {
        Some(arr) => arr.copy()
        None => []
      }
      group.sort_by(compare_charge_line)
      if group.length() == 0 {
        continue
      }

      let ref_row = group[0]
      let mut is_conflict = false
      let mut conflict_reason = ""

      for item in group {
        if item.amount_cents != ref_row.amount_cents {
          is_conflict = true
          conflict_reason = "Inconsistent amount_cents for key '" + lk + "'"
          break
        }
        if item.currency != ref_row.currency {
          is_conflict = true
          conflict_reason = "Inconsistent currency for key '" + lk + "'"
          break
        }
        if item.charge_type != ref_row.charge_type {
          is_conflict = true
          conflict_reason = "Inconsistent charge_type for key '" + lk + "'"
          break
        }
      }

      if is_conflict {
        let rows_sorted : Array[Int32] = []
        for item in group {
          rows_sorted.push(item.source_row)
        }
        rows_sorted.sort()
        conflict_groups.push({
          invoice_id: iid,
          line_key: lk,
          rows: group,
          reason: conflict_reason,
        })
        issues.push({
          code: LineKeyConflict,
          entity_id: iid,
          source_rows: rows_sorted,
          detail: "Quarantined entire conflict group for invoice '" +
          iid +
          "' line_key '" +
          lk +
          "': " +
          conflict_reason,
        })
        continue
      }

      match ref_row.amount_cents {
        Some(amt) => {
          let row_nums : Array[Int32] = []
          for item in group {
            row_nums.push(item.source_row)
          }
          row_nums.sort()
          let kept_row = row_nums[0]
          let dropped : Array[Int32] = []
          let mut i = 1
          while i < row_nums.length() {
            dropped.push(row_nums[i])
            i += 1
          }
          if dropped.length() > 0 {
            exact_duplicates.push({
              invoice_id: iid,
              line_key: lk,
              charge_type: ref_row.charge_type,
              currency: ref_row.currency,
              amount_cents: amt,
              kept_source_row: kept_row,
              dropped_source_rows: dropped,
            })
          }
          accepted_lines.push({
            source_row: kept_row,
            invoice_id: iid,
            line_key: lk,
            charge_type: ref_row.charge_type,
            currency: ref_row.currency,
            amount_cents: amt,
            duplicate_count: dropped.length(),
          })
        }
        None => ()
      }
    }

    // Compute uncontested subtotal only when single valid currency holds (never sum mixed currencies)
    let mut uncontested_sum = 0L
    let mut sum_overflow = false
    for acc in accepted_lines {
      match safe_add_signed(uncontested_sum, acc.amount_cents) {
        Some(v) => uncontested_sum = v
        None => sum_overflow = true
      }
    }
    let uncontested_opt = if has_currency_error ||
      sum_overflow ||
      accepted_lines.length() == 0 {
      None
    } else {
      Some(uncontested_sum)
    }

    // 5. Fail-closed invoice settlement check
    if issues.length() > 0 || conflict_groups.length() > 0 {
      reports.push({
        invoice_id: iid,
        shipment_id,
        currency: header_currency,
        status: Blocked,
        stated_total_cents: stated_total_opt,
        detail_sum_cents: None,
        variance_cents: None,
        uncontested_sum_cents: uncontested_opt,
        accepted_lines,
        exact_duplicates,
        conflict_groups,
        issues,
      })
      continue
    }

    let stated_cents = match stated_total_opt {
      Some(v) => v
      None => 0L
    }

    let var_opt = if sum_overflow {
      None
    } else {
      safe_sub_signed(stated_cents, uncontested_sum)
    }

    match var_opt {
      None => {
        issues.push({
          code: ArithmeticOverflow,
          entity_id: iid,
          source_rows: [],
          detail: "Signed cent arithmetic overflow while reconciling invoice '" +
          iid +
          "'",
        })
        reports.push({
          invoice_id: iid,
          shipment_id,
          currency: header_currency,
          status: Blocked,
          stated_total_cents: stated_total_opt,
          detail_sum_cents: None,
          variance_cents: None,
          uncontested_sum_cents: None,
          accepted_lines,
          exact_duplicates,
          conflict_groups,
          issues,
        })
      }
      Some(variance) => {
        let status = if variance == 0L { Matched } else { VarianceFound }
        reports.push({
          invoice_id: iid,
          shipment_id,
          currency: header_currency,
          status,
          stated_total_cents: Some(stated_cents),
          detail_sum_cents: Some(uncontested_sum),
          variance_cents: Some(variance),
          uncontested_sum_cents: Some(uncontested_sum),
          accepted_lines,
          exact_duplicates,
          conflict_groups,
          issues: [],
        })
      }
    }
  }

  (reports, global_issues)
}

///|
/// Run both shipment chargeable-weight audit and invoice charge reconciliation together.
pub fn audit_all(
  rule : TariffRule,
  parcels : Array[ParcelInput],
  headers : Array[InvoiceHeaderInput],
  lines : Array[ChargeLineInput],
) -> FullAuditReport {
  let shipments = audit_shipments(rule, parcels)
  let (invoices, global_issues) = audit_invoices(headers, lines)
  { shipments, invoices, global_issues, }
}

///|
/// Format exact integer cents as decimal major units across the entire Int64 range
/// including MIN_INT64 (-9223372036854775808L => "-92233720368547758.08").
pub fn format_cents(cents : Int64) -> String {
  let neg = cents < 0L
  let q = cents / 100L
  let r = cents % 100L
  let major = if q < 0L { -q } else { q }
  let minor = if r < 0L { -r } else { r }
  let sign = if neg { "-" } else { "" }
  let minor_str = if minor < 10L {
    "0" + minor.to_string()
  } else {
    minor.to_string()
  }
  sign + major.to_string() + "." + minor_str
}
