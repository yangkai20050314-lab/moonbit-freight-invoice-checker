///|
fn compare_opt_bool(a : Bool?, b : Bool?) -> Int32 {
  match (a, b) {
    (None, None) => 0
    (None, Some(_)) => -1
    (Some(_), None) => 1
    (Some(x), Some(y)) => if x == y { 0 } else if !x && y { -1 } else { 1 }
  }
}

///|
fn compare_contract_pricing(
  a : ContractPricingInput,
  b : ContractPricingInput,
) -> Int32 {
  let c1 = compare_lex(a.shipment_id, b.shipment_id)
  if c1 != 0 {
    return c1
  }
  let c2 = compare_lex(a.currency, b.currency)
  if c2 != 0 {
    return c2
  }
  let c3 = compare_opt_int64(a.rate_per_unit_cents, b.rate_per_unit_cents)
  if c3 != 0 {
    return c3
  }
  let c4 = compare_opt_int64(a.fuel_bps, b.fuel_bps)
  if c4 != 0 {
    return c4
  }
  let c5 = compare_opt_int64(a.fixed_surcharge_cents, b.fixed_surcharge_cents)
  if c5 != 0 {
    return c5
  }
  let c6 = compare_opt_int64(a.fixed_discount_cents, b.fixed_discount_cents)
  if c6 != 0 {
    return c6
  }
  a.source_row.compare(b.source_row)
}

///|
fn compare_receipt(a : PaymentReceiptInput, b : PaymentReceiptInput) -> Int32 {
  let c1 = compare_lex(a.invoice_id, b.invoice_id)
  if c1 != 0 {
    return c1
  }
  let c2 = compare_lex(a.receipt_id, b.receipt_id)
  if c2 != 0 {
    return c2
  }
  let c3 = compare_opt_int64(a.net_paid_cents, b.net_paid_cents)
  if c3 != 0 {
    return c3
  }
  let c4 = compare_opt_bool(a.settled_status, b.settled_status)
  if c4 != 0 {
    return c4
  }
  let c5 = compare_lex(a.currency, b.currency)
  if c5 != 0 {
    return c5
  }
  let c6 = compare_lex(a.raw_amount, b.raw_amount)
  if c6 != 0 {
    return c6
  }
  let c7 = compare_lex(a.raw_status, b.raw_status)
  if c7 != 0 {
    return c7
  }
  a.source_row.compare(b.source_row)
}

///|
/// Euclidean GCD for non-negative Int64 values.
fn gcd_nonneg(a : Int64, b : Int64) -> Int64 {
  let mut x = a
  let mut y = b
  while y != 0L {
    let t = x % y
    x = y
    y = t
  }
  x
}

///|
/// Exact overflow-safe calculation of `(value * rate) / denom` for non-negative integers,
/// returning `Ok(quot)` only when the division is exact (remainder == 0).
/// Uses exact GCD cancellation across `(value, denom)` and `(rate, denom)` before multiplying,
/// so intermediate products never spuriously overflow when the true mathematical result fits in Int64.
fn exact_mul_div_nonneg(
  value : Int64,
  rate : Int64,
  denom : Int64,
) -> Result[Int64, IssueCode] {
  if value < 0L || rate < 0L || denom <= 0L {
    return Err(InvalidContractRate)
  }
  if value == 0L || rate == 0L {
    return Ok(0L)
  }
  let g1 = gcd_nonneg(value, denom)
  let a1 = value / g1
  let d1 = denom / g1
  let g2 = gcd_nonneg(rate, d1)
  let b1 = rate / g2
  let d2 = d1 / g2
  if d2 != 1L {
    return Err(NonExactContractAmount)
  }
  match safe_mul_pos(a1, b1) {
    Some(total) => Ok(total)
    None => Err(ArithmeticOverflow)
  }
}

///|
/// Compute contract expected total `A` from authoritative chargeable weight (mg)
/// and contract pricing terms:
///   base_freight = (chargeable_mg * rate_per_unit_cents) / 1_000_000
///   fuel_pct     = (base_freight * fuel_bps) / 10_000
///   A            = base_freight + fuel_pct + fixed_surcharge - fixed_discount
/// Returns `(base, fuel_pct, fixed_surcharge, fixed_discount, expected_total)` or fail-closed issues.
pub fn compute_contract_expected_cents(
  chargeable_mg : Int64,
  pricing : ContractPricingInput,
) -> Result[(Int64, Int64, Int64, Int64, Int64), Array[AuditIssue]] {
  let issues : Array[AuditIssue] = []
  let sid = trim_exact(pricing.shipment_id)

  if chargeable_mg <= 0L {
    issues.push({
      code: NonPositiveWeight,
      entity_id: sid,
      source_rows: [pricing.source_row],
      detail: "Chargeable weight must be positive to compute contract expected amount",
    })
  }

  let rate = match pricing.rate_per_unit_cents {
    Some(v) => {
      if v < 0L {
        issues.push({
          code: InvalidContractRate,
          entity_id: sid,
          source_rows: [pricing.source_row],
          detail: "Contract rate_per_unit_cents must be non-negative: '" +
          pricing.raw_rate +
          "'",
        })
      }
      v
    }
    None => {
      let code = if trim_exact(pricing.raw_rate) == "" {
        MissingAmount
      } else {
        InvalidContractRate
      }
      issues.push({
        code,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Missing or invalid contract rate_per_unit_cents: '" +
        pricing.raw_rate +
        "'",
      })
      0L
    }
  }

  let bps = match pricing.fuel_bps {
    Some(v) => {
      if v < 0L {
        issues.push({
          code: InvalidContractRate,
          entity_id: sid,
          source_rows: [pricing.source_row],
          detail: "Contract fuel_bps must be non-negative",
        })
      }
      v
    }
    None => {
      issues.push({
        code: InvalidContractRate,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Missing or invalid contract fuel_bps",
      })
      0L
    }
  }

  let fixed_surcharge = match pricing.fixed_surcharge_cents {
    Some(v) => {
      if v < 0L {
        issues.push({
          code: InvalidContractRate,
          entity_id: sid,
          source_rows: [pricing.source_row],
          detail: "Contract fixed_surcharge_cents must be non-negative",
        })
      }
      v
    }
    None => {
      issues.push({
        code: InvalidContractRate,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Missing or invalid contract fixed_surcharge_cents",
      })
      0L
    }
  }

  let fixed_discount = match pricing.fixed_discount_cents {
    Some(v) => {
      if v < 0L {
        issues.push({
          code: InvalidContractRate,
          entity_id: sid,
          source_rows: [pricing.source_row],
          detail: "Contract fixed_discount_cents must be non-negative",
        })
      }
      v
    }
    None => {
      issues.push({
        code: InvalidContractRate,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Missing or invalid contract fixed_discount_cents",
      })
      0L
    }
  }

  if issues.length() > 0 {
    return Err(issues)
  }

  let base_cents = match exact_mul_div_nonneg(chargeable_mg, rate, 1_000_000L) {
    Ok(v) => v
    Err(code) => {
      issues.push({
        code,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Contract base freight calculation failed (overflow or fractional cent)",
      })
      return Err(issues)
    }
  }

  let fuel_pct_cents = match exact_mul_div_nonneg(base_cents, bps, 10_000L) {
    Ok(v) => v
    Err(code) => {
      issues.push({
        code,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Contract percentage fuel surcharge calculation failed (overflow or fractional cent)",
      })
      return Err(issues)
    }
  }

  let sub1 = match safe_add_signed(base_cents, fuel_pct_cents) {
    Some(v) => v
    None => {
      issues.push({
        code: ArithmeticOverflow,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Contract expected total overflow adding fuel surcharge",
      })
      return Err(issues)
    }
  }

  let sub2 = match safe_add_signed(sub1, fixed_surcharge) {
    Some(v) => v
    None => {
      issues.push({
        code: ArithmeticOverflow,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Contract expected total overflow adding fixed surcharge",
      })
      return Err(issues)
    }
  }

  let expected_total = match safe_sub_signed(sub2, fixed_discount) {
    Some(v) => v
    None => {
      issues.push({
        code: ArithmeticOverflow,
        entity_id: sid,
        source_rows: [pricing.source_row],
        detail: "Contract expected total overflow subtracting fixed discount",
      })
      return Err(issues)
    }
  }

  Ok(
    (
      base_cents, fuel_pct_cents, fixed_surcharge, fixed_discount, expected_total,
    ),
  )
}

///|
/// End-to-end 4-quantity (A/B/C/P) reconciliation reusing `audit_shipments` and `audit_invoices`.
/// Strictly separates:
/// - `A`: contract expected amount computed from authoritative chargeable weight & contract pricing
/// - `B`: verified invoice detail line sum (after deduplication & fail-closed checks)
/// - `C`: invoice header stated total (billed amount, never assumed to be paid cash)
/// - `P`: confirmed net paid amount from settled payment receipts (None if unsettled/missing)
///
/// Layer 1 gap: `invoice_gap_cents = C - B` (non-zero => DetailSumMismatch)
/// Layer 2 gap: `payment_gap_cents = P - A` (positive with C==B => CarrierOvercharge)
/// When both gaps are non-zero, both are reported separately and NEVER summed together.
pub fn audit_settlements(
  rule : TariffRule,
  parcels : Array[ParcelInput],
  contracts : Array[ContractPricingInput],
  headers : Array[InvoiceHeaderInput],
  lines : Array[ChargeLineInput],
  receipts : Array[PaymentReceiptInput],
) -> FullSettlementAuditReport {
  let shipments = audit_shipments(rule, parcels)
  let (invoices, inv_global_issues) = audit_invoices(headers, lines)

  let global_issues : Array[AuditIssue] = []
  for gi in inv_global_issues {
    global_issues.push(gi)
  }

  // Index shipment weight reports by exact shipment_id
  let shipment_map : Map[String, ShipmentWeightReport] = Map([])
  for s in shipments {
    shipment_map.set(s.shipment_id, s)
  }

  // Group contract pricing rules by exact shipment_id
  let contract_map : Map[String, Array[ContractPricingInput]] = Map([])
  for c in contracts {
    let sid = trim_exact(c.shipment_id)
    if sid == "" {
      global_issues.push({
        code: MissingShipmentLink,
        entity_id: "CONTRACT",
        source_rows: [c.source_row],
        detail: "Contract pricing row is missing shipment_id",
      })
      continue
    }
    let norm_c : ContractPricingInput = {
      source_row: c.source_row,
      shipment_id: sid,
      currency: trim_exact(c.currency),
      rate_per_unit_cents: c.rate_per_unit_cents,
      fuel_bps: c.fuel_bps,
      fixed_surcharge_cents: c.fixed_surcharge_cents,
      fixed_discount_cents: c.fixed_discount_cents,
      raw_rate: trim_exact(c.raw_rate),
    }
    match contract_map.get(sid) {
      Some(arr) => arr.push(norm_c)
      None => contract_map.set(sid, [norm_c])
    }
  }

  // Group payment receipts by exact invoice_id
  let receipt_map : Map[String, Array[PaymentReceiptInput]] = Map([])
  let known_invoice_ids : Map[String, Bool] = Map([])
  for inv in invoices {
    known_invoice_ids.set(inv.invoice_id, true)
  }
  for r in receipts {
    let iid = trim_exact(r.invoice_id)
    if iid == "" {
      global_issues.push({
        code: MissingInvoiceId,
        entity_id: "RECEIPT",
        source_rows: [r.source_row],
        detail: "Payment receipt row is missing invoice_id",
      })
      continue
    }
    if !known_invoice_ids.contains(iid) {
      global_issues.push({
        code: MissingInvoiceHeader,
        entity_id: iid,
        source_rows: [r.source_row],
        detail: "Payment receipt references unknown invoice '" + iid + "'",
      })
      continue
    }
    let norm_r : PaymentReceiptInput = {
      source_row: r.source_row,
      invoice_id: iid,
      receipt_id: trim_exact(r.receipt_id),
      currency: trim_exact(r.currency),
      net_paid_cents: r.net_paid_cents,
      settled_status: r.settled_status,
      raw_amount: trim_exact(r.raw_amount),
      raw_status: trim_exact(r.raw_status),
    }
    match receipt_map.get(iid) {
      Some(arr) => arr.push(norm_r)
      None => receipt_map.set(iid, [norm_r])
    }
  }

  global_issues.sort_by(fn(a, b) {
    let c = compare_lex(a.entity_id, b.entity_id)
    if c != 0 {
      return c
    }
    let c2 = compare_lex(a.detail, b.detail)
    if c2 != 0 {
      return c2
    }
    if a.source_rows.length() > 0 && b.source_rows.length() > 0 {
      a.source_rows[0].compare(b.source_rows[0])
    } else {
      a.source_rows.length().compare(b.source_rows.length())
    }
  })

  let settlements : Array[InvoiceSettlementReport] = []

  for inv in invoices {
    let iid = inv.invoice_id
    let sid = inv.shipment_id
    let issues : Array[AuditIssue] = []
    let accepted_receipts : Array[AcceptedReceipt] = []
    let duplicate_receipts : Array[DuplicateReceiptRecord] = []
    let receipt_conflicts : Array[ReceiptConflictGroup] = []

    // 1. Propagate invoice-level blocking issues (reuse Layer-1 fail-closed result)
    for ii in inv.issues {
      issues.push(ii)
    }

    // 2. Resolve authoritative shipment chargeable weight
    let mut chargeable_mg_opt : Int64? = None
    if sid == "" {
      issues.push({
        code: MissingShipmentLink,
        entity_id: iid,
        source_rows: [],
        detail: "Invoice '" + iid + "' is missing shipment_id",
      })
    } else {
      match shipment_map.get(sid) {
        None =>
          issues.push({
            code: MissingShipmentLink,
            entity_id: iid,
            source_rows: [],
            detail: "No shipment weight record found for shipment '" + sid + "'",
          })
        Some(shp) =>
          match shp.chargeable_mg {
            Some(mg) => chargeable_mg_opt = Some(mg)
            None =>
              for si in shp.issues {
                issues.push(si)
              }
          }
      }
    }

    // 3. Resolve & validate contract pricing for shipment_id, then compute A
    let mut expected_base_opt : Int64? = None
    let mut expected_fuel_opt : Int64? = None
    let mut expected_surch_opt : Int64? = None
    let mut expected_disc_opt : Int64? = None
    let mut expected_total_opt : Int64? = None

    if sid != "" {
      let contract_rows = match contract_map.get(sid) {
        Some(arr) => arr.copy()
        None => []
      }
      contract_rows.sort_by(compare_contract_pricing)
      if contract_rows.length() == 0 {
        issues.push({
          code: MissingContractPricing,
          entity_id: iid,
          source_rows: [],
          detail: "No contract pricing rule found for shipment '" + sid + "'",
        })
      } else {
        let first_c = contract_rows[0]
        let first_c_cur = match validate_currency(first_c.currency) {
          Ok(cc) => cc
          Err(_) => first_c.currency
        }
        let mut contract_conflict = false
        let c_rows : Array[Int32] = []
        for c in contract_rows {
          c_rows.push(c.source_row)
          let c_cur = match validate_currency(c.currency) {
            Ok(cc) => cc
            Err(_) => c.currency
          }
          if c_cur != first_c_cur ||
            c.rate_per_unit_cents != first_c.rate_per_unit_cents ||
            c.fuel_bps != first_c.fuel_bps ||
            c.fixed_surcharge_cents != first_c.fixed_surcharge_cents ||
            c.fixed_discount_cents != first_c.fixed_discount_cents {
            contract_conflict = true
          }
        }
        c_rows.sort()
        if contract_conflict {
          issues.push({
            code: DuplicateContractPricingConflict,
            entity_id: iid,
            source_rows: c_rows,
            detail: "Conflicting contract pricing rules for shipment '" +
            sid +
            "'",
          })
        } else {
          let mut contract_cur_ok = false
          match validate_currency(first_c.currency) {
            Ok(cc) =>
              if inv.currency != "" && cc != inv.currency {
                issues.push({
                  code: CurrencyMismatch,
                  entity_id: iid,
                  source_rows: [first_c.source_row],
                  detail: "Contract currency '" +
                  cc +
                  "' does not match invoice currency '" +
                  inv.currency +
                  "'",
                })
              } else {
                contract_cur_ok = true
              }
            Err(code) =>
              issues.push({
                code,
                entity_id: iid,
                source_rows: [first_c.source_row],
                detail: "Invalid or missing contract currency: '" +
                first_c.currency +
                "'",
              })
          }
          if contract_cur_ok {
            match chargeable_mg_opt {
              Some(mg) =>
                match compute_contract_expected_cents(mg, first_c) {
                  Ok((base, fuel, surch, disc, total)) => {
                    expected_base_opt = Some(base)
                    expected_fuel_opt = Some(fuel)
                    expected_surch_opt = Some(surch)
                    expected_disc_opt = Some(disc)
                    expected_total_opt = Some(total)
                  }
                  Err(errs) =>
                    for e in errs {
                      issues.push({
                        code: e.code,
                        entity_id: iid,
                        source_rows: e.source_rows,
                        detail: e.detail,
                      })
                    }
                }
              None => ()
            }
          }
        }
      }
    }

    // 4. Validate, deduplicate, and quarantine payment receipts to compute confirmed P
    let raw_receipts = match receipt_map.get(iid) {
      Some(arr) => arr.copy()
      None => []
    }
    raw_receipts.sort_by(compare_receipt)

    let receipt_currencies : Map[String, Bool] = Map([])
    let receipt_currency_list : Array[String] = []
    let all_receipt_rows : Array[Int32] = []
    let by_rid : Map[String, Array[PaymentReceiptInput]] = Map([])
    let rid_list : Array[String] = []

    for r in raw_receipts {
      all_receipt_rows.push(r.source_row)
      let norm_cur = match validate_currency(r.currency) {
        Ok(c) => {
          if !receipt_currencies.contains(c) {
            receipt_currencies.set(c, true)
            receipt_currency_list.push(c)
          }
          c
        }
        Err(code) => {
          issues.push({
            code,
            entity_id: iid,
            source_rows: [r.source_row],
            detail: "Invalid or missing payment receipt currency: '" +
            r.currency +
            "'",
          })
          r.currency
        }
      }

      match r.net_paid_cents {
        Some(_) => ()
        None => {
          let code = if r.raw_amount == "" {
            MissingAmount
          } else {
            InvalidAmount
          }
          issues.push({
            code,
            entity_id: iid,
            source_rows: [r.source_row],
            detail: "Invalid or missing payment receipt amount on '" +
            r.receipt_id +
            "': '" +
            r.raw_amount +
            "'",
          })
        }
      }

      match r.settled_status {
        Some(_) => ()
        None =>
          issues.push({
            code: InvalidSettlementStatus,
            entity_id: iid,
            source_rows: [r.source_row],
            detail: "Invalid or missing settlement status on receipt '" +
            r.receipt_id +
            "': '" +
            r.raw_status +
            "'",
          })
      }

      if r.receipt_id == "" {
        issues.push({
          code: MissingReceiptId,
          entity_id: iid,
          source_rows: [r.source_row],
          detail: "Payment receipt is missing receipt_id for invoice '" +
          iid +
          "'",
        })
        continue
      }

      let norm_entry : PaymentReceiptInput = {
        source_row: r.source_row,
        invoice_id: r.invoice_id,
        receipt_id: r.receipt_id,
        currency: norm_cur,
        net_paid_cents: r.net_paid_cents,
        settled_status: r.settled_status,
        raw_amount: r.raw_amount,
        raw_status: r.raw_status,
      }
      match by_rid.get(r.receipt_id) {
        Some(arr) => arr.push(norm_entry)
        None => {
          by_rid.set(r.receipt_id, [norm_entry])
          rid_list.push(r.receipt_id)
        }
      }
    }

    receipt_currency_list.sort_by(compare_lex)
    all_receipt_rows.sort()
    if receipt_currency_list.length() > 1 {
      let joined = StringBuilder()
      let mut idx = 0
      for c in receipt_currency_list {
        if idx > 0 {
          joined.write_string(", ")
        }
        joined.write_string(c)
        idx += 1
      }
      issues.push({
        code: MixedCurrency,
        entity_id: iid,
        source_rows: all_receipt_rows,
        detail: "Mixed currencies detected across payment receipts for invoice '" +
        iid +
        "': [" +
        joined.to_string() +
        "]",
      })
    } else if receipt_currency_list.length() == 1 &&
      inv.currency != "" &&
      receipt_currency_list[0] != inv.currency {
      issues.push({
        code: CurrencyMismatch,
        entity_id: iid,
        source_rows: all_receipt_rows,
        detail: "Payment receipt currency '" +
        receipt_currency_list[0] +
        "' does not match invoice currency '" +
        inv.currency +
        "'",
      })
    }

    rid_list.sort_by(compare_lex)
    let mut pending_receipt_count : Int32 = 0
    for rid in rid_list {
      let group = match by_rid.get(rid) {
        Some(arr) => arr.copy()
        None => []
      }
      group.sort_by(compare_receipt)
      if group.length() == 0 {
        continue
      }
      let ref_r = group[0]
      let mut is_conflict = false
      let mut reason = ""
      for item in group {
        if item.net_paid_cents != ref_r.net_paid_cents {
          is_conflict = true
          reason = "Inconsistent net_paid_cents for receipt '" + rid + "'"
          break
        }
        if item.currency != ref_r.currency {
          is_conflict = true
          reason = "Inconsistent currency for receipt '" + rid + "'"
          break
        }
        if item.settled_status != ref_r.settled_status {
          is_conflict = true
          reason = "Inconsistent settlement status for receipt '" + rid + "'"
          break
        }
      }
      if is_conflict {
        let rows_sorted : Array[Int32] = []
        for item in group {
          rows_sorted.push(item.source_row)
        }
        rows_sorted.sort()
        receipt_conflicts.push({
          invoice_id: iid,
          receipt_id: rid,
          rows: group,
          reason,
        })
        issues.push({
          code: ReceiptConflict,
          entity_id: iid,
          source_rows: rows_sorted,
          detail: "Quarantined conflicting payment receipt '" +
          rid +
          "' for invoice '" +
          iid +
          "': " +
          reason,
        })
        continue
      }

      match (ref_r.net_paid_cents, ref_r.settled_status) {
        (Some(amt), Some(is_settled)) => {
          let row_nums : Array[Int32] = []
          for item in group {
            row_nums.push(item.source_row)
          }
          row_nums.sort()
          let kept_row = row_nums[0]
          let dropped : Array[Int32] = []
          let mut k = 1
          while k < row_nums.length() {
            dropped.push(row_nums[k])
            k += 1
          }
          if dropped.length() > 0 {
            duplicate_receipts.push({
              invoice_id: iid,
              receipt_id: rid,
              currency: ref_r.currency,
              net_paid_cents: amt,
              is_settled,
              kept_source_row: kept_row,
              dropped_source_rows: dropped,
            })
          }
          if is_settled {
            accepted_receipts.push({
              source_row: kept_row,
              invoice_id: iid,
              receipt_id: rid,
              currency: ref_r.currency,
              net_paid_cents: amt,
              duplicate_count: dropped.length(),
            })
          } else {
            pending_receipt_count += 1
          }
        }
        _ => ()
      }
    }

    let mut settled_paid_opt : Int64? = None
    if accepted_receipts.length() > 0 {
      let mut sum_paid = 0L
      let mut paid_overflow = false
      for ar in accepted_receipts {
        match safe_add_signed(sum_paid, ar.net_paid_cents) {
          Some(v) => sum_paid = v
          None => paid_overflow = true
        }
      }
      if paid_overflow {
        issues.push({
          code: ArithmeticOverflow,
          entity_id: iid,
          source_rows: all_receipt_rows,
          detail: "Signed cent arithmetic overflow summing settled payment receipts for invoice '" +
          iid +
          "'",
        })
      } else {
        settled_paid_opt = Some(sum_paid)
      }
    }

    // 5. Fail-closed gate before computing Layer-1 & Layer-2 gaps
    if inv.status == Blocked ||
      issues.length() > 0 ||
      receipt_conflicts.length() > 0 {
      settlements.push({
        invoice_id: iid,
        shipment_id: sid,
        currency: inv.currency,
        classification: SettlementBlocked,
        chargeable_mg: chargeable_mg_opt,
        expected_base_freight_cents: expected_base_opt,
        expected_fuel_pct_cents: expected_fuel_opt,
        expected_fixed_surcharge_cents: expected_surch_opt,
        expected_fixed_discount_cents: expected_disc_opt,
        expected_total_cents: expected_total_opt,
        detail_sum_cents: inv.detail_sum_cents,
        stated_total_cents: inv.stated_total_cents,
        settled_paid_cents: if issues.length() > 0 {
          None
        } else {
          settled_paid_opt
        },
        invoice_gap_cents: None,
        payment_gap_cents: None,
        billed_vs_expected_cents: None,
        settled_receipt_count: accepted_receipts.length(),
        pending_receipt_count,
        accepted_receipts,
        duplicate_receipts,
        receipt_conflicts,
        issues,
      })
      continue
    }

    // All inputs verified: compute A, B, C, optional P, and independent Layer-1 / Layer-2 gaps
    let a_val = match expected_total_opt {
      Some(v) => v
      None => 0L
    }
    let b_val = match inv.detail_sum_cents {
      Some(v) => v
      None => 0L
    }
    let c_val = match inv.stated_total_cents {
      Some(v) => v
      None => 0L
    }

    let inv_gap_opt = safe_sub_signed(c_val, b_val)
    let billed_gap_opt = safe_sub_signed(c_val, a_val)
    let pay_gap_opt : Result[Int64?, IssueCode] = match settled_paid_opt {
      None => Ok(None)
      Some(p_val) =>
        match safe_sub_signed(p_val, a_val) {
          Some(g) => Ok(Some(g))
          None => Err(ArithmeticOverflow)
        }
    }

    match (inv_gap_opt, billed_gap_opt, pay_gap_opt) {
      (Some(inv_gap), Some(billed_gap), Ok(pay_gap_maybe)) => {
        let classification : SettlementClassification = match pay_gap_maybe {
          None =>
            if inv_gap != 0L {
              if billed_gap > 0L {
                DetailSumMismatchAndUnsettledOverbill
              } else {
                DetailSumMismatch
              }
            } else if billed_gap > 0L {
              UnsettledOverbill
            } else if billed_gap < 0L {
              UnsettledUnderbill
            } else {
              UnsettledMatched
            }
          Some(pay_gap) =>
            if inv_gap != 0L {
              if pay_gap > 0L {
                DetailSumMismatchAndOvercharge
              } else if pay_gap < 0L {
                DetailSumMismatchAndUndercharge
              } else {
                DetailSumMismatch
              }
            } else if pay_gap > 0L {
              CarrierOvercharge
            } else if pay_gap < 0L {
              CarrierUndercharge
            } else {
              SettlementMatched
            }
        }
        settlements.push({
          invoice_id: iid,
          shipment_id: sid,
          currency: inv.currency,
          classification,
          chargeable_mg: chargeable_mg_opt,
          expected_base_freight_cents: expected_base_opt,
          expected_fuel_pct_cents: expected_fuel_opt,
          expected_fixed_surcharge_cents: expected_surch_opt,
          expected_fixed_discount_cents: expected_disc_opt,
          expected_total_cents: Some(a_val),
          detail_sum_cents: Some(b_val),
          stated_total_cents: Some(c_val),
          settled_paid_cents: settled_paid_opt,
          invoice_gap_cents: Some(inv_gap),
          payment_gap_cents: pay_gap_maybe,
          billed_vs_expected_cents: Some(billed_gap),
          settled_receipt_count: accepted_receipts.length(),
          pending_receipt_count,
          accepted_receipts,
          duplicate_receipts,
          receipt_conflicts,
          issues: [],
        })
      }
      _ => {
        issues.push({
          code: ArithmeticOverflow,
          entity_id: iid,
          source_rows: [],
          detail: "Signed cent arithmetic overflow computing invoice or settlement gaps",
        })
        settlements.push({
          invoice_id: iid,
          shipment_id: sid,
          currency: inv.currency,
          classification: SettlementBlocked,
          chargeable_mg: chargeable_mg_opt,
          expected_base_freight_cents: expected_base_opt,
          expected_fuel_pct_cents: expected_fuel_opt,
          expected_fixed_surcharge_cents: expected_surch_opt,
          expected_fixed_discount_cents: expected_disc_opt,
          expected_total_cents: expected_total_opt,
          detail_sum_cents: inv.detail_sum_cents,
          stated_total_cents: inv.stated_total_cents,
          settled_paid_cents: None,
          invoice_gap_cents: None,
          payment_gap_cents: None,
          billed_vs_expected_cents: None,
          settled_receipt_count: accepted_receipts.length(),
          pending_receipt_count,
          accepted_receipts,
          duplicate_receipts,
          receipt_conflicts,
          issues,
        })
      }
    }
  }

  { shipments, invoices, settlements, global_issues, }
}
