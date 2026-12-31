///|
fn hex_nibble(v : Int32) -> Char {
  if v < 10 {
    Int32::unsafe_to_char(48 + v)
  } else {
    Int32::unsafe_to_char(87 + v)
  }
}

///|
/// RFC 8259 compliant JSON string escaping covering quotes, backslashes,
/// and all ASCII control characters U+0000 through U+001F.
fn json_escape(s : String) -> String {
  let buf = StringBuilder()
  buf.write_char('"')
  for c in s.to_array() {
    let code = c.to_int()
    if c == '"' {
      buf.write_string("\\\"")
    } else if c == '\\' {
      buf.write_string("\\\\")
    } else if code == 0x08 {
      buf.write_string("\\b")
    } else if code == 0x0C {
      buf.write_string("\\f")
    } else if code == 0x0A {
      buf.write_string("\\n")
    } else if code == 0x0D {
      buf.write_string("\\r")
    } else if code == 0x09 {
      buf.write_string("\\t")
    } else if code >= 0 && code < 0x20 {
      buf.write_string("\\u00")
      buf.write_char(hex_nibble(code / 16))
      buf.write_char(hex_nibble(code % 16))
    } else {
      buf.write_char(c)
    }
  }
  buf.write_char('"')
  buf.to_string()
}

///|
fn format_opt_mg(v : Int64?) -> String {
  match v {
    Some(x) => format_mg_as_kg(x) + " kg"
    None => "BLOCKED"
  }
}

///|
fn format_opt_cents_signed(v : Int64?) -> String {
  match v {
    Some(x) => {
      let prefix = if x > 0L { "+" } else { "" }
      prefix + x.to_string() + " cents (" + prefix + format_cents(x) + ")"
    }
    None => "BLOCKED"
  }
}

///|
fn format_opt_int64_json(v : Int64?) -> String {
  match v {
    Some(x) => x.to_string()
    None => "null"
  }
}

///|
fn format_rows_list(rows : Array[Int32]) -> String {
  let buf = StringBuilder()
  buf.write_char('[')
  let mut i = 0
  for r in rows {
    if i > 0 {
      buf.write_string(", ")
    }
    buf.write_string(r.to_string())
    i += 1
  }
  buf.write_char(']')
  buf.to_string()
}

///|
/// Render a deterministic human-readable Markdown audit report with full source-row traceability.
pub fn render_markdown_report(report : FullAuditReport) -> String {
  let buf = StringBuilder()
  buf.write_string("# Freight Invoice Audit Report\n\n")

  buf.write_string("## 1. Shipment Chargeable Weight Audit\n\n")
  if report.shipments.length() == 0 {
    buf.write_string("_No shipment records supplied._\n\n")
  } else {
    buf.write_string(
      "| Shipment ID | Status | Chargeable (Contract) | Per-Piece Sum | Consolidated Ref | Mode Gap | Issues |\n",
    )
    buf.write_string("|---|---|---:|---:|---:|---:|---:|\n")
    for s in report.shipments {
      buf.write_string("| `")
      buf.write_string(s.shipment_id)
      buf.write_string("` | ")
      buf.write_string(s.status.label())
      buf.write_string(" | ")
      buf.write_string(format_opt_mg(s.chargeable_mg))
      buf.write_string(" | ")
      buf.write_string(format_opt_mg(s.per_piece_total_mg))
      buf.write_string(" | ")
      buf.write_string(format_opt_mg(s.consolidated_chargeable_mg))
      buf.write_string(" | ")
      buf.write_string(format_opt_mg(s.consolidation_gap_mg))
      buf.write_string(" | ")
      buf.write_string(s.issues.length().to_string())
      buf.write_string(" |\n")
    }
    buf.write_string("\n")
    for s in report.shipments {
      if s.issues.length() > 0 {
        buf.write_string("- **Shipment `")
        buf.write_string(s.shipment_id)
        buf.write_string("` BLOCKED**:\n")
        for iss in s.issues {
          buf.write_string("  - `[")
          buf.write_string(iss.code.label())
          buf.write_string("]` rows=")
          buf.write_string(format_rows_list(iss.source_rows))
          buf.write_string(": ")
          buf.write_string(iss.detail)
          buf.write_string("\n")
        }
      }
    }
    buf.write_string("\n")
  }

  buf.write_string("## 2. Invoice Charge Reconciliation\n\n")
  if report.invoices.length() == 0 {
    buf.write_string("_No invoice records supplied._\n\n")
  } else {
    buf.write_string(
      "| Invoice ID | Currency | Status | Stated (cents) | Verified Details (cents) | Variance (Stated - Details) | Uncontested Ref | Duplicates | Conflicts |\n",
    )
    buf.write_string("|---|---|---|---:|---:|---:|---:|---:|---:|\n")
    for inv in report.invoices {
      let stated_str = match inv.stated_total_cents {
        Some(v) => v.to_string()
        None => "MISSING"
      }
      let det_str = match inv.detail_sum_cents {
        Some(v) => v.to_string()
        None => "BLOCKED"
      }
      let uncont_str = match inv.uncontested_sum_cents {
        Some(v) => v.to_string()
        None => "N/A"
      }
      buf.write_string("| `")
      buf.write_string(inv.invoice_id)
      buf.write_string("` | ")
      buf.write_string(if inv.currency == "" { "-" } else { inv.currency })
      buf.write_string(" | ")
      buf.write_string(inv.status.label())
      buf.write_string(" | ")
      buf.write_string(stated_str)
      buf.write_string(" | ")
      buf.write_string(det_str)
      buf.write_string(" | ")
      buf.write_string(format_opt_cents_signed(inv.variance_cents))
      buf.write_string(" | ")
      buf.write_string(uncont_str)
      buf.write_string(" | ")
      buf.write_string(inv.exact_duplicates.length().to_string())
      buf.write_string(" | ")
      buf.write_string(inv.conflict_groups.length().to_string())
      buf.write_string(" |\n")
    }
    buf.write_string("\n")
    for inv in report.invoices {
      if inv.exact_duplicates.length() > 0 ||
        inv.conflict_groups.length() > 0 ||
        inv.issues.length() > 0 {
        buf.write_string("### Invoice `")
        buf.write_string(inv.invoice_id)
        buf.write_string("` Audit Notes\n")
        for d in inv.exact_duplicates {
          buf.write_string("- **Exact duplicate** key=`")
          buf.write_string(d.line_key)
          buf.write_string("` kept_row=")
          buf.write_string(d.kept_source_row.to_string())
          buf.write_string(" dropped_rows=")
          buf.write_string(format_rows_list(d.dropped_source_rows))
          buf.write_string(" amount=")
          buf.write_string(d.amount_cents.to_string())
          buf.write_string(" cents\n")
        }
        for cg in inv.conflict_groups {
          buf.write_string("- **Quarantined conflict** key=`")
          buf.write_string(cg.line_key)
          buf.write_string("` (")
          buf.write_string(cg.rows.length().to_string())
          buf.write_string(" rows): ")
          buf.write_string(cg.reason)
          buf.write_string("\n")
        }
        for iss in inv.issues {
          buf.write_string("- **[")
          buf.write_string(iss.code.label())
          buf.write_string("]** rows=")
          buf.write_string(format_rows_list(iss.source_rows))
          buf.write_string(": ")
          buf.write_string(iss.detail)
          buf.write_string("\n")
        }
        buf.write_string("\n")
      }
    }
  }

  if report.global_issues.length() > 0 {
    buf.write_string("## 3. Global Input Issues\n\n")
    for gi in report.global_issues {
      buf.write_string("- **[")
      buf.write_string(gi.code.label())
      buf.write_string("]** rows=")
      buf.write_string(format_rows_list(gi.source_rows))
      buf.write_string(": ")
      buf.write_string(gi.detail)
      buf.write_string("\n")
    }
  }
  buf.to_string()
}

///|
/// Render a deterministic machine-readable JSON audit report.
pub fn render_json_report(report : FullAuditReport) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"shipments\":[")
  let mut si = 0
  for s in report.shipments {
    if si > 0 {
      buf.write_char(',')
    }
    buf.write_string("{\"shipment_id\":")
    buf.write_string(json_escape(s.shipment_id))
    buf.write_string(",\"status\":")
    buf.write_string(json_escape(s.status.label()))
    buf.write_string(",\"chargeable_mg\":")
    buf.write_string(format_opt_int64_json(s.chargeable_mg))
    buf.write_string(",\"per_piece_total_mg\":")
    buf.write_string(format_opt_int64_json(s.per_piece_total_mg))
    buf.write_string(",\"consolidated_chargeable_mg\":")
    buf.write_string(format_opt_int64_json(s.consolidated_chargeable_mg))
    buf.write_string(",\"consolidation_gap_mg\":")
    buf.write_string(format_opt_int64_json(s.consolidation_gap_mg))
    buf.write_string(",\"issue_count\":")
    buf.write_string(s.issues.length().to_string())
    buf.write_char('}')
    si += 1
  }
  buf.write_string("],\"invoices\":[")
  let mut ii = 0
  for inv in report.invoices {
    if ii > 0 {
      buf.write_char(',')
    }
    buf.write_string("{\"invoice_id\":")
    buf.write_string(json_escape(inv.invoice_id))
    buf.write_string(",\"currency\":")
    buf.write_string(json_escape(inv.currency))
    buf.write_string(",\"status\":")
    buf.write_string(json_escape(inv.status.label()))
    buf.write_string(",\"stated_total_cents\":")
    buf.write_string(format_opt_int64_json(inv.stated_total_cents))
    buf.write_string(",\"detail_sum_cents\":")
    buf.write_string(format_opt_int64_json(inv.detail_sum_cents))
    buf.write_string(",\"variance_cents\":")
    buf.write_string(format_opt_int64_json(inv.variance_cents))
    buf.write_string(",\"uncontested_sum_cents\":")
    buf.write_string(format_opt_int64_json(inv.uncontested_sum_cents))
    buf.write_string(",\"exact_duplicate_count\":")
    buf.write_string(inv.exact_duplicates.length().to_string())
    buf.write_string(",\"conflict_group_count\":")
    buf.write_string(inv.conflict_groups.length().to_string())
    buf.write_string(",\"issue_count\":")
    buf.write_string(inv.issues.length().to_string())
    buf.write_char('}')
    ii += 1
  }
  buf.write_string("],\"global_issue_count\":")
  buf.write_string(report.global_issues.length().to_string())
  buf.write_char('}')
  buf.to_string()
}

///|
fn format_opt_cents_plain(v : Int64?, fallback : String) -> String {
  match v {
    Some(x) => x.to_string()
    None => fallback
  }
}

///|
fn format_opt_cents_signed_or(v : Int64?, fallback : String) -> String {
  match v {
    Some(x) => {
      let prefix = if x > 0L { "+" } else { "" }
      prefix + x.to_string() + " (" + prefix + format_cents(x) + ")"
    }
    None => fallback
  }
}

///|
/// Render a deterministic Markdown table for 4-quantity (A/B/C/P) settlement classification,
/// clearly separating Layer-1 invoice sum gaps (C - B) from Layer-2 payment gaps (P - A).
pub fn render_settlement_markdown_report(
  report : FullSettlementAuditReport,
) -> String {
  let buf = StringBuilder()
  buf.write_string(
    "## Contract Expected vs. Invoice vs. Settled Payment Audit (A/B/C/P)\n\n",
  )
  if report.settlements.length() == 0 {
    buf.write_string("_No settlement records supplied._\n\n")
  } else {
    buf.write_string(
      "| Invoice ID | Shipment | Currency | Classification | Expected A (cents) | Details B (cents) | Stated C (cents) | Settled P (cents) | Invoice Gap C-B | Payment Gap P-A |\n",
    )
    buf.write_string("|---|---|---|---|---:|---:|---:|---:|---:|---:|\n")
    for st in report.settlements {
      let p_fallback = if st.classification == SettlementBlocked {
        "BLOCKED"
      } else {
        "UNSETTLED"
      }
      let pay_gap_fallback = if st.classification == SettlementBlocked {
        "BLOCKED"
      } else {
        "PENDING_RECEIPT"
      }
      buf.write_string("| `")
      buf.write_string(st.invoice_id)
      buf.write_string("` | `")
      buf.write_string(st.shipment_id)
      buf.write_string("` | ")
      buf.write_string(if st.currency == "" { "-" } else { st.currency })
      buf.write_string(" | ")
      buf.write_string(st.classification.label())
      buf.write_string(" | ")
      buf.write_string(format_opt_cents_plain(st.expected_total_cents, "N/A"))
      buf.write_string(" | ")
      buf.write_string(format_opt_cents_plain(st.detail_sum_cents, "BLOCKED"))
      buf.write_string(" | ")
      buf.write_string(format_opt_cents_plain(st.stated_total_cents, "MISSING"))
      buf.write_string(" | ")
      buf.write_string(
        format_opt_cents_plain(st.settled_paid_cents, p_fallback),
      )
      buf.write_string(" | ")
      buf.write_string(
        format_opt_cents_signed_or(st.invoice_gap_cents, "BLOCKED"),
      )
      buf.write_string(" | ")
      buf.write_string(
        format_opt_cents_signed_or(st.payment_gap_cents, pay_gap_fallback),
      )
      buf.write_string(" |\n")
    }
    buf.write_string("\n")
    for st in report.settlements {
      if st.issues.length() > 0 ||
        st.duplicate_receipts.length() > 0 ||
        st.receipt_conflicts.length() > 0 {
        buf.write_string("### Settlement `")
        buf.write_string(st.invoice_id)
        buf.write_string("` Notes\n")
        for dr in st.duplicate_receipts {
          buf.write_string("- **Exact duplicate receipt** id=`")
          buf.write_string(dr.receipt_id)
          buf.write_string("` kept_row=")
          buf.write_string(dr.kept_source_row.to_string())
          buf.write_string(" dropped_rows=")
          buf.write_string(format_rows_list(dr.dropped_source_rows))
          buf.write_string("\n")
        }
        for rc in st.receipt_conflicts {
          buf.write_string("- **Quarantined receipt conflict** id=`")
          buf.write_string(rc.receipt_id)
          buf.write_string("`: ")
          buf.write_string(rc.reason)
          buf.write_string("\n")
        }
        for iss in st.issues {
          buf.write_string("- **[")
          buf.write_string(iss.code.label())
          buf.write_string("]** rows=")
          buf.write_string(format_rows_list(iss.source_rows))
          buf.write_string(": ")
          buf.write_string(iss.detail)
          buf.write_string("\n")
        }
        buf.write_string("\n")
      }
    }
  }
  buf.to_string()
}

///|
/// Render deterministic machine-readable JSON for 4-quantity (A/B/C/P) settlement reconciliation.
pub fn render_settlement_json_report(
  report : FullSettlementAuditReport,
) -> String {
  let buf = StringBuilder()
  buf.write_string("{\"settlements\":[")
  let mut i = 0
  for st in report.settlements {
    if i > 0 {
      buf.write_char(',')
    }
    buf.write_string("{\"invoice_id\":")
    buf.write_string(json_escape(st.invoice_id))
    buf.write_string(",\"shipment_id\":")
    buf.write_string(json_escape(st.shipment_id))
    buf.write_string(",\"currency\":")
    buf.write_string(json_escape(st.currency))
    buf.write_string(",\"classification\":")
    buf.write_string(json_escape(st.classification.label()))
    buf.write_string(",\"chargeable_mg\":")
    buf.write_string(format_opt_int64_json(st.chargeable_mg))
    buf.write_string(",\"expected_total_cents\":")
    buf.write_string(format_opt_int64_json(st.expected_total_cents))
    buf.write_string(",\"detail_sum_cents\":")
    buf.write_string(format_opt_int64_json(st.detail_sum_cents))
    buf.write_string(",\"stated_total_cents\":")
    buf.write_string(format_opt_int64_json(st.stated_total_cents))
    buf.write_string(",\"settled_paid_cents\":")
    buf.write_string(format_opt_int64_json(st.settled_paid_cents))
    buf.write_string(",\"invoice_gap_cents\":")
    buf.write_string(format_opt_int64_json(st.invoice_gap_cents))
    buf.write_string(",\"payment_gap_cents\":")
    buf.write_string(format_opt_int64_json(st.payment_gap_cents))
    buf.write_string(",\"billed_vs_expected_cents\":")
    buf.write_string(format_opt_int64_json(st.billed_vs_expected_cents))
    buf.write_string(",\"settled_receipt_count\":")
    buf.write_string(st.settled_receipt_count.to_string())
    buf.write_string(",\"pending_receipt_count\":")
    buf.write_string(st.pending_receipt_count.to_string())
    buf.write_string(",\"issue_count\":")
    buf.write_string(st.issues.length().to_string())
    buf.write_char('}')
    i += 1
  }
  buf.write_string("],\"global_issue_count\":")
  buf.write_string(report.global_issues.length().to_string())
  buf.write_char('}')
  buf.to_string()
}
