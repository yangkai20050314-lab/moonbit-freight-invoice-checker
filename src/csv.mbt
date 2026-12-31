///|
/// Parse an RFC 4180 CSV document into physical rows with 1-based line numbers
/// and optional per-row structural error reason (fail-closed on malformed quotes).
/// Handles CRLF/LF line endings, quoted fields, multiline quoted fields, and escaped quotes ("").
pub fn parse_csv_rows_checked(
  content : String,
) -> Array[(Int32, Array[String], String?)] {
  let chars = content.to_array()
  let len = chars.length()
  let rows : Array[(Int32, Array[String], String?)] = []
  let mut i = 0
  let mut line_no : Int32 = 1

  // Strip UTF-8 BOM if present
  if len > 0 && chars[0].to_int() == 0xFEFF {
    i = 1
  }

  while i < len {
    let row_start_line = line_no
    let fields : Array[String] = []
    let mut has_any_char = false
    let mut row_error : String? = None

    while i < len {
      let buf = StringBuilder()
      if chars[i] == '"' {
        has_any_char = true
        i += 1
        let mut closed = false
        while i < len {
          if chars[i] == '"' {
            if i + 1 < len && chars[i + 1] == '"' {
              buf.write_char('"')
              i += 2
            } else {
              closed = true
              i += 1
              break
            }
          } else {
            if chars[i] == '\n' {
              line_no += 1
            }
            buf.write_char(chars[i])
            i += 1
          }
        }
        if !closed && row_error == None {
          row_error = Some("Unclosed quoted field")
        }
        // Skip optional trailing spaces/tabs before delimiter or line break
        while i < len && (chars[i] == ' ' || chars[i] == '\t') {
          i += 1
        }
        // Any non-delimiter characters after a closing quote indicate malformed CSV
        if closed &&
          i < len &&
          chars[i] != ',' &&
          chars[i] != '\r' &&
          chars[i] != '\n' {
          if row_error == None {
            row_error = Some("Unexpected characters after closing quote")
          }
          while i < len &&
                chars[i] != ',' &&
                chars[i] != '\r' &&
                chars[i] != '\n' {
            buf.write_char(chars[i])
            i += 1
          }
        }
        fields.push(buf.to_string())
        if i < len && chars[i] == ',' {
          i += 1
          if i == len || chars[i] == '\r' || chars[i] == '\n' {
            fields.push("")
          }
          continue
        }
      } else {
        while i < len && chars[i] != ',' && chars[i] != '\r' && chars[i] != '\n' {
          has_any_char = true
          if chars[i] == '"' && row_error == None {
            row_error = Some("Unexpected quote inside unquoted field")
          }
          buf.write_char(chars[i])
          i += 1
        }
        fields.push(buf.to_string())
        if i < len && chars[i] == ',' {
          has_any_char = true
          i += 1
          if i == len || chars[i] == '\r' || chars[i] == '\n' {
            fields.push("")
          }
          continue
        }
      }

      if i < len && chars[i] == '\r' {
        i += 1
        if i < len && chars[i] == '\n' {
          i += 1
        }
        line_no += 1
        break
      } else if i < len && chars[i] == '\n' {
        i += 1
        line_no += 1
        break
      } else {
        break
      }
    }

    if has_any_char {
      rows.push((row_start_line, fields, row_error))
    }
  }
  rows
}

///|
/// Parse an RFC 4180 CSV document into physical rows with 1-based line numbers.
/// For strict malformed-row diagnostics, prefer `parse_csv_rows_checked`.
pub fn parse_csv_rows(content : String) -> Array[(Int32, Array[String])] {
  let checked = parse_csv_rows_checked(content)
  let out : Array[(Int32, Array[String])] = []
  for item in checked {
    let (line_no, fields, _) = item
    out.push((line_no, fields))
  }
  out
}

///|
/// Append one decimal digit (0..9) into a signed Int64 accumulator with exact bounds
/// checking across the full Int64 range [MIN_INT64, MAX_INT64] including -9223372036854775808.
fn push_decimal_digit(acc : Int64, d : Int64, neg : Bool) -> Int64? {
  if neg {
    if acc < (MIN_INT64 + d) / 10L {
      return None
    }
    Some(acc * 10L - d)
  } else {
    if acc > (MAX_INT64 - d) / 10L {
      return None
    }
    Some(acc * 10L + d)
  }
}

///|
/// Strictly parse a base-10 decimal string into scaled fixed-point Int64.
/// - `scale_digits`: number of fractional decimal places (0 for integer cents, 2 for centi-cm, 6 for mg).
/// - `allow_negative`: whether leading '-' is permitted.
/// Supports full Int64 domain including MIN_INT64 (-9223372036854775808) when negative is allowed.
/// Rejects empty strings, formula prefixes ('='), non-digits, non-zero excess decimal places,
/// and overflow without ever silently substituting 0.
pub fn parse_decimal_scaled(
  raw : String,
  scale_digits : Int32,
  allow_negative : Bool,
) -> Int64? {
  let trimmed = trim_exact(raw)
  if trimmed == "" || scale_digits < 0 || scale_digits > 9 {
    return None
  }
  let chars = trimmed.to_array()
  let len = chars.length()
  let mut idx = 0
  let mut neg = false

  if chars[0] == '-' {
    if !allow_negative {
      return None
    }
    neg = true
    idx = 1
  } else if chars[0] == '+' {
    idx = 1
  }

  if idx >= len {
    return None
  }

  let mut acc = 0L
  let mut frac_digits : Int32 = 0
  let mut saw_dot = false
  let mut saw_digit = false

  while idx < len {
    let c = chars[idx]
    if c == '.' {
      if saw_dot {
        return None
      }
      saw_dot = true
      idx += 1
      continue
    }
    let code = c.to_int()
    if code < 48 || code > 57 {
      return None
    }
    let d = (code - 48).to_int64()
    saw_digit = true
    if !saw_dot {
      match push_decimal_digit(acc, d, neg) {
        Some(v) => acc = v
        None => return None
      }
    } else if frac_digits >= scale_digits {
      if d != 0L {
        return None
      }
    } else {
      match push_decimal_digit(acc, d, neg) {
        Some(v) => acc = v
        None => return None
      }
      frac_digits += 1
    }
    idx += 1
  }

  if !saw_digit {
    return None
  }

  let mut pad = scale_digits - frac_digits
  while pad > 0 {
    match push_decimal_digit(acc, 0L, neg) {
      Some(v) => acc = v
      None => return None
    }
    pad -= 1
  }
  Some(acc)
}

///|
/// Strictly parse an exact integer string (e.g. integer cents "13000", "-500", "-9223372036854775808").
pub fn parse_exact_int64(raw : String, allow_negative : Bool) -> Int64? {
  parse_decimal_scaled(raw, 0, allow_negative)
}

///|
fn field_at(fields : Array[String], idx : Int32) -> String {
  if idx >= 0 && idx < fields.length() {
    fields[idx]
  } else {
    ""
  }
}

///|
/// Parse parcels CSV with header:
/// `shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit`
/// Preserves leading zeros on IDs and fails closed on missing, invalid, or malformed CSV rows.
pub fn parse_parcels_csv(content : String) -> Array[ParcelInput] {
  let rows = parse_csv_rows_checked(content)
  let out : Array[ParcelInput] = []
  let mut first = true
  for item in rows {
    let (line_no, fields, row_err) = item
    if first {
      first = false
      if row_err == None &&
        normalize_token(field_at(fields, 0)) == "shipment_id" {
        continue
      }
    }
    match row_err {
      Some(_) =>
        out.push({
          source_row: line_no,
          shipment_id: trim_exact(field_at(fields, 0)),
          parcel_id: trim_exact(field_at(fields, 1)),
          length_centi: None,
          width_centi: None,
          height_centi: None,
          length_unit_raw: trim_exact(field_at(fields, 5)),
          actual_mg: None,
          weight_unit_raw: trim_exact(field_at(fields, 7)),
        })
      None =>
        out.push({
          source_row: line_no,
          shipment_id: trim_exact(field_at(fields, 0)),
          parcel_id: trim_exact(field_at(fields, 1)),
          length_centi: parse_decimal_scaled(field_at(fields, 2), 2, false),
          width_centi: parse_decimal_scaled(field_at(fields, 3), 2, false),
          height_centi: parse_decimal_scaled(field_at(fields, 4), 2, false),
          length_unit_raw: trim_exact(field_at(fields, 5)),
          actual_mg: parse_decimal_scaled(field_at(fields, 6), 6, false),
          weight_unit_raw: trim_exact(field_at(fields, 7)),
        })
    }
  }
  out
}

///|
/// Parse invoice headers CSV with header:
/// `invoice_id,shipment_id,currency,stated_total_cents`
/// Fails closed if a row contains malformed CSV quotes.
pub fn parse_invoice_headers_csv(content : String) -> Array[InvoiceHeaderInput] {
  let rows = parse_csv_rows_checked(content)
  let out : Array[InvoiceHeaderInput] = []
  let mut first = true
  for item in rows {
    let (line_no, fields, row_err) = item
    if first {
      first = false
      if row_err == None && normalize_token(field_at(fields, 0)) == "invoice_id" {
        continue
      }
    }
    let raw_total = trim_exact(field_at(fields, 3))
    match row_err {
      Some(err) =>
        out.push({
          source_row: line_no,
          invoice_id: trim_exact(field_at(fields, 0)),
          shipment_id: trim_exact(field_at(fields, 1)),
          currency: trim_exact(field_at(fields, 2)),
          stated_total_cents: None,
          raw_total: "[MALFORMED_CSV: " + err + "] " + raw_total,
        })
      None =>
        out.push({
          source_row: line_no,
          invoice_id: trim_exact(field_at(fields, 0)),
          shipment_id: trim_exact(field_at(fields, 1)),
          currency: trim_exact(field_at(fields, 2)),
          stated_total_cents: parse_exact_int64(raw_total, true),
          raw_total,
        })
    }
  }
  out
}

///|
/// Parse charge detail lines CSV with header:
/// `invoice_id,line_key,charge_type,currency,amount_cents`
/// Fails closed if a row contains malformed CSV quotes.
pub fn parse_charge_lines_csv(content : String) -> Array[ChargeLineInput] {
  let rows = parse_csv_rows_checked(content)
  let out : Array[ChargeLineInput] = []
  let mut first = true
  for item in rows {
    let (line_no, fields, row_err) = item
    if first {
      first = false
      if row_err == None && normalize_token(field_at(fields, 0)) == "invoice_id" {
        continue
      }
    }
    let raw_amount = trim_exact(field_at(fields, 4))
    match row_err {
      Some(err) =>
        out.push({
          source_row: line_no,
          invoice_id: trim_exact(field_at(fields, 0)),
          line_key: trim_exact(field_at(fields, 1)),
          charge_type: trim_exact(field_at(fields, 2)),
          currency: trim_exact(field_at(fields, 3)),
          amount_cents: None,
          raw_amount: "[MALFORMED_CSV: " + err + "] " + raw_amount,
        })
      None =>
        out.push({
          source_row: line_no,
          invoice_id: trim_exact(field_at(fields, 0)),
          line_key: trim_exact(field_at(fields, 1)),
          charge_type: trim_exact(field_at(fields, 2)),
          currency: trim_exact(field_at(fields, 3)),
          amount_cents: parse_exact_int64(raw_amount, true),
          raw_amount,
        })
    }
  }
  out
}

///|
/// Parse contract pricing CSV with header:
/// `shipment_id,currency,rate_per_unit_cents,fuel_bps,fixed_surcharge_cents,fixed_discount_cents`
/// Preserves leading zeros on `shipment_id` and fails closed on missing, invalid, or malformed CSV rows.
pub fn parse_contract_pricings_csv(
  content : String,
) -> Array[ContractPricingInput] {
  let rows = parse_csv_rows_checked(content)
  let out : Array[ContractPricingInput] = []
  let mut first = true
  for item in rows {
    let (line_no, fields, row_err) = item
    if first {
      first = false
      if row_err == None &&
        normalize_token(field_at(fields, 0)) == "shipment_id" {
        continue
      }
    }
    let raw_rate = trim_exact(field_at(fields, 2))
    match row_err {
      Some(err) =>
        out.push({
          source_row: line_no,
          shipment_id: trim_exact(field_at(fields, 0)),
          currency: trim_exact(field_at(fields, 1)),
          rate_per_unit_cents: None,
          fuel_bps: None,
          fixed_surcharge_cents: None,
          fixed_discount_cents: None,
          raw_rate: "[MALFORMED_CSV: " + err + "] " + raw_rate,
        })
      None =>
        out.push({
          source_row: line_no,
          shipment_id: trim_exact(field_at(fields, 0)),
          currency: trim_exact(field_at(fields, 1)),
          rate_per_unit_cents: parse_exact_int64(raw_rate, false),
          fuel_bps: parse_exact_int64(trim_exact(field_at(fields, 3)), false),
          fixed_surcharge_cents: parse_exact_int64(
            trim_exact(field_at(fields, 4)),
            false,
          ),
          fixed_discount_cents: parse_exact_int64(
            trim_exact(field_at(fields, 5)),
            false,
          ),
          raw_rate,
        })
    }
  }
  out
}

///|
fn parse_settlement_status(raw : String) -> Bool? {
  let tok = normalize_token(raw)
  if tok == "settled" ||
    tok == "paid" ||
    tok == "true" ||
    tok == "yes" ||
    tok == "1" {
    Some(true)
  } else if tok == "pending" ||
    tok == "unsettled" ||
    tok == "false" ||
    tok == "no" ||
    tok == "0" {
    Some(false)
  } else {
    None
  }
}

///|
/// Parse payment receipts CSV with header:
/// `invoice_id,receipt_id,currency,net_paid_cents,settlement_status`
/// Preserves leading zeros on IDs and fails closed on missing, invalid, or malformed CSV rows.
pub fn parse_payment_receipts_csv(
  content : String,
) -> Array[PaymentReceiptInput] {
  let rows = parse_csv_rows_checked(content)
  let out : Array[PaymentReceiptInput] = []
  let mut first = true
  for item in rows {
    let (line_no, fields, row_err) = item
    if first {
      first = false
      if row_err == None && normalize_token(field_at(fields, 0)) == "invoice_id" {
        continue
      }
    }
    let raw_amount = trim_exact(field_at(fields, 3))
    let raw_status = trim_exact(field_at(fields, 4))
    match row_err {
      Some(err) =>
        out.push({
          source_row: line_no,
          invoice_id: trim_exact(field_at(fields, 0)),
          receipt_id: trim_exact(field_at(fields, 1)),
          currency: trim_exact(field_at(fields, 2)),
          net_paid_cents: None,
          settled_status: None,
          raw_amount: "[MALFORMED_CSV: " + err + "] " + raw_amount,
          raw_status,
        })
      None =>
        out.push({
          source_row: line_no,
          invoice_id: trim_exact(field_at(fields, 0)),
          receipt_id: trim_exact(field_at(fields, 1)),
          currency: trim_exact(field_at(fields, 2)),
          net_paid_cents: parse_exact_int64(raw_amount, true),
          settled_status: parse_settlement_status(raw_status),
          raw_amount,
          raw_status,
        })
    }
  }
  out
}
