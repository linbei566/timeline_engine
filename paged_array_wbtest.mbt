///|
test "paged snapshots share the table and detach only touched pages" {
  let original = PagedArray::makei(262144, i => i)
  let copy = original.copy()
  let untouched = copy.copy()
  assert_true(physical_equal(original.pages, copy.pages))
  assert_true(physical_equal(copy.pages, untouched.pages))
  copy[0] = -1
  let first = copy.pages[0].items
  let table = copy.pages
  copy[255] = -2
  copy[262143] = -3
  assert_true(physical_equal(first, copy.pages[0].items))
  assert_true(physical_equal(table, copy.pages))
  assert_false(physical_equal(original.pages, copy.pages))
  assert_true(physical_equal(original.pages, untouched.pages))
  let mut detached = 0
  for i in 0..<original.pages.length() {
    let page = copy.pages[i].items
    if !physical_equal(original.pages[i].items, page) {
      detached += page.length()
    }
  }
  assert_eq(table.length(), 1024)
  assert_eq(detached, 512)
  // Either side can split again, including a handle that was never edited.
  original[0] = 1
  untouched[256] = 2
  assert_eq(untouched[0], 0)
  assert_eq(original[256], 256)
  assert_eq(copy[256], 256)
}
