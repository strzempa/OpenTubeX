const DEFAULT_CONTROL_SIZE = 44
const DEFAULT_CONTROL_GAP = 8

/**
 * Calculates how many cards fit without relying on rounded layout properties.
 *
 * @param {number} containerWidth
 * @param {number} itemCount
 * @param {number} itemMinWidth
 * @param {number} itemGap
 * @param {number} [rows] how many rows of cards a page shows
 * @param {number} [maxColumns] the most cards a row shows; wider shelves make the cards wider instead
 * @returns {{ pageSize: number, columns: number, showControls: boolean }}
 */
export function getHomeShelfLayout(containerWidth, itemCount, itemMinWidth, itemGap, rows = 1, maxColumns = Infinity) {
  const normalizedItemCount = Math.max(0, Math.floor(itemCount))
  const normalizedRows = Math.max(1, Math.floor(rows))
  const columnLimit = Math.max(1, Math.floor(maxColumns))

  if (!Number.isFinite(containerWidth) || containerWidth <= 0) {
    return {
      // ResizeObserver measures after mounting. Keep that first render bounded
      // instead of mounting the entire library only to remove it a frame later.
      pageSize: 1,
      columns: 1,
      showControls: false,
    }
  }

  const fullWidthCapacity = Math.min(columnLimit, getCapacity(containerWidth, itemMinWidth, itemGap))
  if (normalizedItemCount <= fullWidthCapacity * normalizedRows) {
    return {
      pageSize: Math.max(1, normalizedItemCount),
      columns: Math.max(1, Math.min(fullWidthCapacity, normalizedItemCount)),
      showControls: false,
    }
  }

  const pageWidth = containerWidth - 2 * DEFAULT_CONTROL_SIZE - 2 * DEFAULT_CONTROL_GAP
  const columns = Math.min(columnLimit, getCapacity(pageWidth, itemMinWidth, itemGap))
  return {
    pageSize: columns * normalizedRows,
    columns,
    showControls: true,
  }
}

function getCapacity(width, itemMinWidth, itemGap) {
  return Math.max(1, Math.floor((width + itemGap) / (itemMinWidth + itemGap)))
}
