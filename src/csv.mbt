///|
/// Parse an RFC 4180 CSV document into physical rows with 1-based line numbers.
/// Handles CRLF/LF line endings, quoted fields, and escaped double quotes ("").
/// Empty lines are skipped while preserving accurate physical line numbers.
pub fn parse_csv_rows(content : String) -> Array[(Int32, Array[String])] {
  let chars = content.to_array()
  let len = chars.length()
  let rows : Array[(Int32, Array[String])] = []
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

    while i < len {
      let buf = StringBuilder()
      if chars[i] == '"' {
        has_any_char = true
        i += 1
        while i < len {
          if chars[i] == '"' {
            if i + 1 < len && chars[i + 1] == '"' {
              buf.write_char('"')
              i += 2
            } else {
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
        // Skip optional trailing spaces before delimiter/newline
        while i < len && (chars[i] == ' ' || chars[i] == '\t') {
          i += 1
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
      rows.push((row_start_line, fields))
    }
  }
  rows
}

///|
/// Strictly parse a base-10 decimal string into scaled fixed-point Int64.
/// - `scale_digits`: number of fractional decimal places (2 for cents/centi-cm, 6 for mg).
/// - `allow_negative`: whether leading '-' is permitted.
/// Rejects empty strings, formula prefixes ('='), non-digits, extra decimal places,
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

  let mut int_part = 0L
  let mut frac_part = 0L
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
      if int_part > (MAX_INT64 - d) / 10L {
        return None
      }
      int_part = int_part * 10L + d
    } else if frac_digits >= scale_digits {
      // Reject silent truncation unless trailing digit is strictly zero?
      // Fail-closed: disallow precision loss beyond declared scale.
      if d != 0L {
        return None
      }
    } else {
      frac_part = frac_part * 10L + d
      frac_digits += 1
    }
    idx += 1
  }

  if !saw_digit {
    return None
  }

  let mut mul = 1L
  let mut k : Int32 = 0
  while k < scale_digits {
    mul = mul * 10L
    k += 1
  }
  let mut pad = scale_digits - frac_digits
  while pad > 0 {
    frac_part = frac_part * 10L
    pad -= 1
  }

  let scaled_int = match safe_mul_pos(int_part, mul) {
    Some(v) => v
    None => return None
  }
  let abs_total = match safe_add_pos(scaled_int, frac_part) {
    Some(v) => v
    None => return None
  }
  if neg {
    Some(-abs_total)
  } else {
    Some(abs_total)
  }
}

///|
/// Strictly parse an exact integer string (e.g. integer cents "13000" or "-500").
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
/// Preserves leading zeros on IDs and marks missing/invalid numeric values as None.
pub fn parse_parcels_csv(content : String) -> Array[ParcelInput] {
  let rows = parse_csv_rows(content)
  let out : Array[ParcelInput] = []
  let mut first = true
  for pair in rows {
    let (line_no, fields) = pair
    if first {
      first = false
      // Skip header line if first column looks like a header label
      if normalize_token(field_at(fields, 0)) == "shipment_id" {
        continue
      }
    }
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
  out
}

///|
/// Parse invoice headers CSV with header:
/// `invoice_id,shipment_id,currency,stated_total_cents`
pub fn parse_invoice_headers_csv(content : String) -> Array[InvoiceHeaderInput] {
  let rows = parse_csv_rows(content)
  let out : Array[InvoiceHeaderInput] = []
  let mut first = true
  for pair in rows {
    let (line_no, fields) = pair
    if first {
      first = false
      if normalize_token(field_at(fields, 0)) == "invoice_id" {
        continue
      }
    }
    let raw_total = trim_exact(field_at(fields, 3))
    out.push({
      source_row: line_no,
      invoice_id: trim_exact(field_at(fields, 0)),
      shipment_id: trim_exact(field_at(fields, 1)),
      currency: trim_exact(field_at(fields, 2)),
      stated_total_cents: parse_exact_int64(raw_total, true),
      raw_total,
    })
  }
  out
}

///|
/// Parse charge detail lines CSV with header:
/// `invoice_id,line_key,charge_type,currency,amount_cents`
pub fn parse_charge_lines_csv(content : String) -> Array[ChargeLineInput] {
  let rows = parse_csv_rows(content)
  let out : Array[ChargeLineInput] = []
  let mut first = true
  for pair in rows {
    let (line_no, fields) = pair
    if first {
      first = false
      if normalize_token(field_at(fields, 0)) == "invoice_id" {
        continue
      }
    }
    let raw_amount = trim_exact(field_at(fields, 4))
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
  out
}
