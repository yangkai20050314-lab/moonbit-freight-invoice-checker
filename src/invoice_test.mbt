///|
/// Build GPT baseline T4 headers (invoice "001" => 13000, invoice "1" => 900).
fn baseline_headers(
  inv001_total : Int64,
) -> Array[@freight_invoice_checker.InvoiceHeaderInput] {
  [
    {
      source_row: 2,
      invoice_id: "001",
      shipment_id: "001",
      currency: "USD",
      stated_total_cents: Some(inv001_total),
      raw_total: inv001_total.to_string(),
    },
    {
      source_row: 3,
      invoice_id: "1",
      shipment_id: "1",
      currency: "USD",
      stated_total_cents: Some(900L),
      raw_total: "900",
    },
  ]
}

///|
/// Build GPT baseline T4 rows R1..R4.
fn baseline_lines() -> Array[@freight_invoice_checker.ChargeLineInput] {
  [
    {
      source_row: 1,
      invoice_id: "001",
      line_key: "F01",
      charge_type: "BASE_FREIGHT",
      currency: "USD",
      amount_cents: Some(12000L),
      raw_amount: "12000",
    },
    {
      source_row: 2,
      invoice_id: "001",
      line_key: "F02",
      charge_type: "FUEL_SURCHARGE",
      currency: "USD",
      amount_cents: Some(1500L),
      raw_amount: "1500",
    },
    {
      source_row: 3,
      invoice_id: "001",
      line_key: "F03",
      charge_type: "REBATE",
      currency: "USD",
      amount_cents: Some(-500L),
      raw_amount: "-500",
    },
    {
      source_row: 4,
      invoice_id: "1",
      line_key: "F01",
      charge_type: "BASE_FREIGHT",
      currency: "USD",
      amount_cents: Some(900L),
      raw_amount: "900",
    },
  ]
}

///|
test "T4 baseline: invoice 001 (12000+1500-500=13000) and invoice 1 (900) reconcile independently" {
  let (reports, global_issues) = @freight_invoice_checker.audit_invoices(
    baseline_headers(13000L),
    baseline_lines(),
  )
  assert_eq(global_issues.length(), 0)
  assert_eq(reports.length(), 2)

  // "001" and "1" remain distinct text keys
  let r001 = reports[0]
  assert_eq(r001.invoice_id, "001")
  assert_eq(r001.status, @freight_invoice_checker.Matched)
  assert_eq(r001.accepted_lines.length(), 3)
  assert_eq(r001.detail_sum_cents, Some(13000L))
  assert_eq(r001.variance_cents, Some(0L))

  let r1 = reports[1]
  assert_eq(r1.invoice_id, "1")
  assert_eq(r1.status, @freight_invoice_checker.Matched)
  assert_eq(r1.accepted_lines.length(), 1)
  assert_eq(r1.detail_sum_cents, Some(900L))
  assert_eq(r1.variance_cents, Some(0L))
}

///|
test "T5 overcharge +7 cents: invoice 001 stated 13007 vs details 13000; invoice 1 unaffected" {
  let (reports, global_issues) = @freight_invoice_checker.audit_invoices(
    baseline_headers(13007L),
    baseline_lines(),
  )
  assert_eq(global_issues.length(), 0)
  assert_eq(reports.length(), 2)

  let r001 = reports[0]
  assert_eq(r001.invoice_id, "001")
  assert_eq(r001.status, @freight_invoice_checker.VarianceFound)
  assert_eq(r001.stated_total_cents, Some(13007L))
  assert_eq(r001.detail_sum_cents, Some(13000L))
  // Positive variance => carrier stated total exceeds detail sum by +7 cents
  assert_eq(r001.variance_cents, Some(7L))
  assert_eq(@freight_invoice_checker.format_cents(7L), "0.07")
  assert_eq(r001.accepted_lines[0].source_row, 1)
  assert_eq(r001.accepted_lines[1].source_row, 2)
  assert_eq(r001.accepted_lines[2].source_row, 3)

  // Invoice "1" stays clean
  let r1 = reports[1]
  assert_eq(r1.invoice_id, "1")
  assert_eq(r1.status, @freight_invoice_checker.Matched)
  assert_eq(r1.detail_sum_cents, Some(900L))
  assert_eq(r1.variance_cents, Some(0L))
}

///|
test "T6a exact duplicate R5 of R2 is counted once and repeatable runs stay idempotent" {
  let lines = baseline_lines()
  let r5_dup : @freight_invoice_checker.ChargeLineInput = {
    source_row: 5,
    invoice_id: "001",
    line_key: "F02",
    charge_type: "FUEL_SURCHARGE",
    currency: "USD",
    amount_cents: Some(1500L),
    raw_amount: "1500",
  }
  lines.push(r5_dup)
  let headers = baseline_headers(13000L)
  let (run1, g1) = @freight_invoice_checker.audit_invoices(headers, lines)
  let (run2, g2) = @freight_invoice_checker.audit_invoices(headers, lines)
  assert_eq(g1.length(), 0)
  assert_eq(run1, run2)
  assert_eq(g1, g2)

  let r001 = run1[0]
  assert_eq(r001.status, @freight_invoice_checker.Matched)
  assert_eq(r001.detail_sum_cents, Some(13000L))
  assert_eq(r001.variance_cents, Some(0L))
  assert_eq(r001.exact_duplicates.length(), 1)
  assert_eq(r001.exact_duplicates[0].line_key, "F02")
  assert_eq(r001.exact_duplicates[0].kept_source_row, 2)
  assert_eq(r001.exact_duplicates[0].dropped_source_rows, [5])
}

///|
test "T6b conflict R2/R5/R6 across all 6 permutations quarantines all 3 rows, blocks 001, keeps uncontested 11500 separate, and keeps invoice 1 at 900" {
  let base = baseline_lines()
  let r1 = base[0]
  let r2 = base[1]
  let r3 = base[2]
  let r4 = base[3]
  let r5 : @freight_invoice_checker.ChargeLineInput = {
    source_row: 5,
    invoice_id: "001",
    line_key: "F02",
    charge_type: "FUEL_SURCHARGE",
    currency: "USD",
    amount_cents: Some(1500L),
    raw_amount: "1500",
  }
  let r6 : @freight_invoice_checker.ChargeLineInput = {
    source_row: 6,
    invoice_id: "001",
    line_key: "F02",
    charge_type: "FUEL_SURCHARGE",
    currency: "USD",
    amount_cents: Some(1600L),
    raw_amount: "1600",
  }
  let headers = baseline_headers(13000L)

  // All 3! = 6 permutations of (R2, R5, R6)
  let perms : Array[Array[@freight_invoice_checker.ChargeLineInput]] = [
    [r1, r2, r5, r6, r3, r4],
    [r1, r2, r6, r5, r3, r4],
    [r4, r5, r2, r6, r1, r3],
    [r3, r5, r6, r2, r4, r1],
    [r6, r2, r5, r1, r4, r3],
    [r4, r6, r5, r2, r3, r1],
  ]

  let (ref_reports, ref_global) = @freight_invoice_checker.audit_invoices(
    headers,
    perms[0],
  )
  assert_eq(ref_global.length(), 0)
  for p in perms {
    let (rep, glob) = @freight_invoice_checker.audit_invoices(headers, p)
    assert_eq(rep, ref_reports)
    assert_eq(glob, ref_global)
  }

  let r001 = ref_reports[0]
  assert_eq(r001.invoice_id, "001")
  assert_eq(r001.status, @freight_invoice_checker.Blocked)
  // Must NOT report verified total or variance while F02 conflict is unresolved
  assert_eq(r001.detail_sum_cents, None)
  assert_eq(r001.variance_cents, None)
  // Uncontested lines (R1 12000 + R3 -500 = 11500) kept strictly as reference subtotal only
  assert_eq(r001.uncontested_sum_cents, Some(11500L))
  assert_eq(r001.accepted_lines.length(), 2)
  assert_eq(r001.conflict_groups.length(), 1)
  assert_eq(r001.conflict_groups[0].line_key, "F02")
  assert_eq(r001.conflict_groups[0].rows.length(), 3)
  assert_eq(r001.issues[0].code, @freight_invoice_checker.LineKeyConflict)
  assert_eq(r001.issues[0].source_rows, [2, 5, 6])

  // Invoice "1" must still reconcile cleanly to 900
  let inv1 = ref_reports[1]
  assert_eq(inv1.invoice_id, "1")
  assert_eq(inv1.status, @freight_invoice_checker.Matched)
  assert_eq(inv1.detail_sum_cents, Some(900L))
  assert_eq(inv1.variance_cents, Some(0L))
}

///|
test "T7 mixed currency on 001 F02=EUR blocks 001 without FX conversion while invoice 1 still passes" {
  let headers = baseline_headers(13000L)
  let lines : Array[@freight_invoice_checker.ChargeLineInput] = [
    {
      source_row: 1,
      invoice_id: "001",
      line_key: "F01",
      charge_type: "BASE_FREIGHT",
      currency: "USD",
      amount_cents: Some(12000L),
      raw_amount: "12000",
    },
    {
      source_row: 2,
      invoice_id: "001",
      line_key: "F02",
      charge_type: "FUEL_SURCHARGE",
      currency: "EUR",
      amount_cents: Some(1500L),
      raw_amount: "1500",
    },
    {
      source_row: 3,
      invoice_id: "001",
      line_key: "F03",
      charge_type: "REBATE",
      currency: "USD",
      amount_cents: Some(-500L),
      raw_amount: "-500",
    },
    {
      source_row: 4,
      invoice_id: "1",
      line_key: "F01",
      charge_type: "BASE_FREIGHT",
      currency: "USD",
      amount_cents: Some(900L),
      raw_amount: "900",
    },
  ]
  let (reports, _) = @freight_invoice_checker.audit_invoices(headers, lines)
  assert_eq(reports.length(), 2)

  let r001 = reports[0]
  assert_eq(r001.invoice_id, "001")
  assert_eq(r001.status, @freight_invoice_checker.Blocked)
  assert_eq(r001.detail_sum_cents, None)
  assert_eq(r001.variance_cents, None)
  assert_eq(r001.uncontested_sum_cents, None)
  assert_eq(r001.issues[0].code, @freight_invoice_checker.MixedCurrency)

  // Invoice "1" must remain independent and Matched at 900
  let r1 = reports[1]
  assert_eq(r1.invoice_id, "1")
  assert_eq(r1.status, @freight_invoice_checker.Matched)
  assert_eq(r1.detail_sum_cents, Some(900L))
  assert_eq(r1.variance_cents, Some(0L))
}

///|
test "P0 regression: invoice with no detail lines (zero or non-zero stated total) is blocked, while explicit zero line passes" {
  let headers : Array[@freight_invoice_checker.InvoiceHeaderInput] = [
    {
      source_row: 2,
      invoice_id: "EMPTY-ZERO",
      shipment_id: "S1",
      currency: "USD",
      stated_total_cents: Some(0L),
      raw_total: "0",
    },
    {
      source_row: 3,
      invoice_id: "EMPTY-POS",
      shipment_id: "S2",
      currency: "USD",
      stated_total_cents: Some(500L),
      raw_total: "500",
    },
    {
      source_row: 4,
      invoice_id: "VALID-ZERO",
      shipment_id: "S3",
      currency: "USD",
      stated_total_cents: Some(0L),
      raw_total: "0",
    },
  ]
  let lines : Array[@freight_invoice_checker.ChargeLineInput] = [
    {
      source_row: 10,
      invoice_id: "VALID-ZERO",
      line_key: "F01",
      charge_type: "WAIVED_FEE",
      currency: "USD",
      amount_cents: Some(0L),
      raw_amount: "0",
    },
  ]
  let (reports, global_issues) = @freight_invoice_checker.audit_invoices(
    headers, lines,
  )
  assert_eq(global_issues.length(), 0)
  assert_eq(reports.length(), 3)

  // EMPTY-POS
  assert_eq(reports[0].invoice_id, "EMPTY-POS")
  assert_eq(reports[0].status, @freight_invoice_checker.Blocked)
  assert_eq(reports[0].detail_sum_cents, None)
  assert_eq(reports[0].variance_cents, None)
  assert_eq(reports[0].uncontested_sum_cents, None)
  assert_eq(
    reports[0].issues[0].code,
    @freight_invoice_checker.MissingChargeLines,
  )
  assert_eq(reports[0].issues[0].source_rows, [3])

  // EMPTY-ZERO (critical P0 case: must NOT match 0 == 0 when lines are missing!)
  assert_eq(reports[1].invoice_id, "EMPTY-ZERO")
  assert_eq(reports[1].status, @freight_invoice_checker.Blocked)
  assert_eq(reports[1].detail_sum_cents, None)
  assert_eq(reports[1].variance_cents, None)
  assert_eq(reports[1].uncontested_sum_cents, None)
  assert_eq(
    reports[1].issues[0].code,
    @freight_invoice_checker.MissingChargeLines,
  )
  assert_eq(reports[1].issues[0].source_rows, [2])

  // VALID-ZERO (explicit 0-cent detail line legitimately reconciles to 0)
  assert_eq(reports[2].invoice_id, "VALID-ZERO")
  assert_eq(reports[2].status, @freight_invoice_checker.Matched)
  assert_eq(reports[2].detail_sum_cents, Some(0L))
  assert_eq(reports[2].variance_cents, Some(0L))
}
