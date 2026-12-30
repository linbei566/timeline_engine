///|
priv struct DataPage[T] {
  items : FixedArray[T]
  mut shared : Bool
}

///|
/// A fixed-length, copy-on-write array. Store immutable items or supply a
/// deep `clone_item` callback. Only `copy()` creates an independent handle;
/// ordinary assignment aliases the same mutable array.
struct PagedArray[T] {
  length : Int32
  page_size : Int32
  clone_item : ((T) -> T)?
  mut pages : FixedArray[DataPage[T]]
  mut shared : Bool
}

///|
/// Initialize in index order. A negative length or nonpositive page size panics.
/// For mutable items, supply a pure deep copy function. It runs on each item
/// entering or leaving the array (initialization, write and read). Edit a
/// returned value and assign it back to persist the edit.
pub fn[T] PagedArray::makei(
  length : Int32,
  init : (Int32) -> T,
  page_size~ : Int32 = 256,
  clone_item~ : ((T) -> T)? = None,
) -> PagedArray[T] {
  guard! length >= 0 && page_size > 0
  // Avoid overflow for large page sizes. Never pad a partial last page.
  let count = if length == 0 { 0 } else { 1 + (length - 1) / page_size }
  let pages = FixedArray::makei(count, fn(i) {
    let start = i * page_size
    let items = FixedArray::makei((length - start).min(page_size), fn(j) {
      clone_val(clone_item, init(start + j))
    })
    { items, shared: false, }
  })
  { length, page_size, clone_item, pages, shared: false, }
}

///|
/// Number of elements, including the partial final page.
pub fn[T] PagedArray::length(self : PagedArray[T]) -> Int32 {
  self.length
}

///|
/// Create an independent handle in O(1). Both handles share the page table
/// until their next write. No items are cloned.
pub fn[T] PagedArray::copy(self : PagedArray[T]) -> PagedArray[T] {
  self.shared = true
  { ..self, shared: true, }
}

///|
/// Read one item, panicking on an invalid index.
#alias("_[_]")
pub fn[T] PagedArray::at(self : PagedArray[T], index : Int32) -> T {
  guard! index >= 0 && index < self.length
  let page = self.pages[index / self.page_size]
  clone_val(self.clone_item, page.items[index % self.page_size])
}

///|
/// Read one item or return `None` for an invalid index.
pub fn[T] PagedArray::get(self : PagedArray[T], index : Int32) -> T? {
  guard index >= 0 && index < self.length else { None }
  Some(self[index])
}

///|
/// Iterate in index order over a snapshot taken now. Later writes to this
/// handle do not affect the iterator. Each item is cloned on demand when
/// `clone_item` is configured.
pub fn[T] PagedArray::iter(self : PagedArray[T]) -> Iter[T] {
  let snapshot = self.copy()
  let mut i = 0
  Iter(
    fn() {
      guard i < snapshot.length else { None }
      let item = snapshot[i]
      i += 1
      Some(item)
    },
    size_hint=self.length,
  )
}

///|
/// Materialize a fresh array, applying `clone_item` to every element if set.
pub fn[T] PagedArray::to_array(self : PagedArray[T]) -> Array[T] {
  Array::makei(self.length, i => self[i])
}

///|
/// Compare elements in order, independent of page size or sharing. Shared
/// pages compare equal without visiting their elements. This assumes
/// reflexive equality (exclude NaNs) and value-preserving clone hooks.
pub impl[T : Eq] Eq for PagedArray[T] with fn equal(self, other) {
  guard self.length == other.length else { return false }
  if physical_equal(self.pages, other.pages) {
    return true
  }
  if self.page_size != other.page_size {
    for i in 0..<self.length {
      guard self[i] == other[i] else { return false }
    }
    return true
  }
  for i in 0..<self.pages.length() {
    let left = self.pages[i].items
    let right = other.pages[i].items
    if physical_equal(left, right) {
      continue
    }
    // User-defined Eq implementations must not receive stored mutable items.
    for j in 0..<left.length() {
      guard clone_val(self.clone_item, left[j]) ==
        clone_val(other.clone_item, right[j]) else {
        return false
      }
    }
  }
  true
}

///|
/// Show the logical sequence as an array, omitting internal page metadata.
pub impl[T : Debug] Debug for PagedArray[T] with fn to_repr(self) {
  Repr(self.to_array())
}

///|
/// Set one item, panicking on an invalid index. The first write after a copy
/// separates the page table. Each shared page is copied once when first edited.
#alias("_[_]=_")
pub fn[T] PagedArray::set(
  self : PagedArray[T],
  index : Int32,
  value : T,
) -> Unit {
  guard! index >= 0 && index < self.length
  let value = clone_val(self.clone_item, value)
  if self.shared {
    // A shared table already protects all its pages. Promote that protection
    // to individual pages before either table can be edited independently.
    for page in self.pages {
      page.shared = true
    }
    self.pages = self.pages.copy()
    self.shared = false
  }
  let i = index / self.page_size
  let page = self.pages[i]
  if page.shared {
    // Items never escape without clone_item. Copying slots suffices here.
    self.pages[i] = { items: page.items.copy(), shared: false, }
  }
  self.pages[i].items[index % self.page_size] = value
}
