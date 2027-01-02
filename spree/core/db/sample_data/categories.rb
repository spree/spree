# Descriptions and pictures for the departments, which the product import can
# only name. Anything a store has already filled in stays as it is. The picture
# is fetched in the background, so an unreachable one is left out rather than
# failing the load.
store = Spree::Current.store

image_base_url = 'https://spree.sh/rails/active_storage/blobs/proxy'

{
  'Bedroom' => [
    'Linen, cotton and wool for slow mornings.',
    'eyJfcmFpbHMiOnsiZGF0YSI6Mzg1OTc0LCJwdXIiOiJibG9iX2lkIn19--f3767f7b1abf364dc17319b4590ff246369632ef/categories-bedroom.jpg'
  ],
  'Bath' => [
    'Towels, robes and small things for the basin.',
    'eyJfcmFpbHMiOnsiZGF0YSI6Mzg1OTcyLCJwdXIiOiJibG9iX2lkIn19--269cef7b864a255d5cfe329c6db556b4b9e05386/categories-bath.jpg'
  ],
  'Kitchen' => [
    'Stoneware, glass and linen for every day and every guest.',
    'eyJfcmFpbHMiOnsiZGF0YSI6Mzg1OTgxLCJwdXIiOiJibG9iX2lkIn19--74e71fa3f1a011f590f77ebae4624774b36c5862/categories-kitchen-and-dining.jpg'
  ],
  'Decor' => [
    'Vases, mirrors, rugs and baskets that finish a room.',
    'eyJfcmFpbHMiOnsiZGF0YSI6Mzg1OTkxLCJwdXIiOiJibG9iX2lkIn19--e9cab9a87ab2fb1a40c1d2fc2fe8bce099314db2/categories-decor.jpg'
  ],
  'Lighting' => [
    'Warm light, from ceiling to bedside.',
    'eyJfcmFpbHMiOnsiZGF0YSI6Mzg2MDAzLCJwdXIiOiJibG9iX2lkIn19--2232b4e73b8f4106b2cc696d77e7733defd970f6/categories-lighting.jpg'
  ],
  'Furniture' => [
    'Oak, rattan and boucle, built to stay.',
    'eyJfcmFpbHMiOnsiZGF0YSI6Mzg2MDA2LCJwdXIiOiJibG9iX2lkIn19--abfca9c11e432e7bb53f9e848f0583a0c797a241/categories-furniture.jpg'
  ],
  'Fragrance' => [
    'Candles, diffusers and sprays, blended in small batches.',
    'eyJfcmFpbHMiOnsiZGF0YSI6Mzg2MDEzLCJwdXIiOiJibG9iX2lkIn19--1337ab994a9094312d547ca6c0120f3c12e2a25c/categories-fragrance.jpg'
  ],
  'Kids' => [
    'Soft, safe and small enough to love for years.',
    'eyJfcmFpbHMiOnsiZGF0YSI6Mzg2MDIxLCJwdXIiOiJibG9iX2lkIn19--cee783365a9be89fb9abacbc8ac2a7f7f3e520df/categories-kids-and-baby.jpg'
  ]
}.each do |name, (description, image_path)|
  # Found by name, then permalink, in the store's language, as the import does.
  category = I18n.with_locale(store.default_locale) do
    departments = store.categories.where(parent: nil)
    department = departments.with_matching_name(name).first || departments.find_by(permalink: name.to_url)
    department.update!(description: description) if department && department.description.blank?
    department
  end
  next if category.nil? || category.image.attached?

  Spree::SampleData::CategoryImageJob.perform_later(category.id, 'Spree::Category', "#{image_base_url}/#{image_path}")
end
