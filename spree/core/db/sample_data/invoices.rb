# An invoice and a receipt on the first two sample orders, so the order page's
# Documents card and the invoice list have something to show. Uploaded through
# the same workflow as the dashboards, with a one-page PDF built in memory so
# seeding stays offline.
store = Spree::Current.store

orders = store.orders.complete.where.missing(:invoices).order(:completed_at).limit(2).to_a
return if orders.empty?

sample_pdf = lambda do |lines|
  text = lines.each_with_index.map { |line, i| "BT /F1 12 Tf 60 #{760 - (i * 20)} Td (#{line}) Tj ET" }.join("\n")
  objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>',
    "<< /Length #{text.bytesize} >>\nstream\n#{text}\nendstream",
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>'
  ]
  pdf = +"%PDF-1.4\n"
  offsets = objects.each_with_index.map do |body, i|
    offset = pdf.bytesize
    pdf << "#{i + 1} 0 obj\n#{body}\nendobj\n"
    offset
  end
  xref = pdf.bytesize
  pdf << "xref\n0 #{objects.size + 1}\n0000000000 65535 f \n"
  offsets.each { |offset| pdf << format("%010d 00000 n \n", offset) }
  pdf << "trailer\n<< /Size #{objects.size + 1} /Root 1 0 R >>\nstartxref\n#{xref}\n%%EOF\n"
end

orders.zip(%w[invoice receipt]).each do |order, kind|
  number = "#{kind == 'invoice' ? 'INV' : 'REC'}-#{order.completed_at.year}-0001"
  issued_on = order.completed_at.to_date
  total = order.total
  tax_total = order.tax_total
  pdf = sample_pdf.call([
    "#{kind.capitalize} #{number}",
    "Order #{order.number}, issued #{issued_on}",
    "Net #{total - tax_total} #{order.currency}",
    "Tax #{tax_total} #{order.currency}",
    "Total #{total} #{order.currency}"
  ])

  result = Spree::Invoices::Create.call(
    parent: order,
    attributes: {
      kind: kind, number: number, issued_on: issued_on, supplied_on: issued_on,
      total: total, net_total: total - tax_total, tax_total: tax_total, currency: order.currency,
      file: { io: StringIO.new(pdf), filename: "#{number}.pdf", content_type: 'application/pdf' }
    }
  )
  puts "  Skipping #{kind} on #{order.number}: #{result.error}" unless result.success?
end
