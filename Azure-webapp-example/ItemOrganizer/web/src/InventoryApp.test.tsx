import { render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, expect, test, vi } from 'vitest'
import {
  Analysis,
  ApiError,
  Container,
  InventoryApi,
  InventoryItem,
  Summary,
} from './api'
import { InventoryApp } from './InventoryApp'

beforeEach(() => {
  Object.defineProperty(URL, 'createObjectURL', {
    configurable: true,
    value: vi.fn().mockReturnValue('blob:photo'),
  })
  Object.defineProperty(URL, 'revokeObjectURL', {
    configurable: true,
    value: vi.fn(),
  })
})

const summary: Summary = {
  containers: 1,
  photos: 0,
  items: 1,
  analysesInProgress: 0,
  unassignedItems: 1,
}

const container: Container = {
  id: 'container-1',
  name: 'Office',
  description: null,
  location: 'Upstairs',
  labels: ['work'],
  itemCount: 0,
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
}

const item: InventoryItem = {
  id: 'item-1',
  name: 'Tape',
  description: null,
  category: 'Supplies',
  quantity: 1,
  confidence: null,
  photoId: null,
  analysisId: null,
  containerId: null,
  suggestedContainerId: null,
  assignmentStatus: 'unassigned',
  hasCrop: false,
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
}

const completedAnalysis: Analysis = {
  id: 'analysis-1',
  photoId: 'photo-1',
  status: 'completed',
  itemIds: [],
  detections: [
    {
      id: 'detection-1',
      name: 'Tape',
      description: null,
      category: 'Supplies',
      quantity: 1,
      confidence: 0.9,
      suggestedContainerId: 'container-1',
      predictedBoundingBox: {
        x: 0.1,
        y: 0.2,
        width: 0.4,
        height: 0.3,
      },
      reviewedBoundingBox: {
        x: 0.1,
        y: 0.2,
        width: 0.4,
        height: 0.3,
      },
      reviewStatus: 'pending',
      reviewedName: null,
      reviewedDescription: null,
      reviewedCategory: null,
      reviewedQuantity: null,
      selectedContainerId: null,
      resultingItemId: null,
    },
  ],
  defaultContainerId: null,
  warnings: [],
  errorCode: null,
  errorMessage: null,
  correlationId: null,
  startedAt: '2026-01-01T00:00:01Z',
  completedAt: '2026-01-01T00:00:02Z',
  cancellationRequestedAt: null,
  cancelledAt: null,
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:02Z',
}

function createApi(): InventoryApi {
  return {
    getSummary: vi.fn().mockResolvedValue(summary),
    listContainers: vi.fn().mockResolvedValue([container]),
    listItems: vi
      .fn()
      .mockResolvedValue({ items: [item], continuationToken: null }),
    listContainerItems: vi
      .fn()
      .mockResolvedValue({ items: [item], continuationToken: null }),
    createContainer: vi.fn().mockResolvedValue(container),
    updateContainer: vi.fn().mockResolvedValue(container),
    deleteContainer: vi.fn().mockResolvedValue(undefined),
    createItem: vi.fn().mockResolvedValue(item),
    updateItem: vi.fn().mockResolvedValue(item),
    deleteItem: vi.fn().mockResolvedValue(undefined),
    assignItem: vi
      .fn()
      .mockResolvedValue({ ...item, assignmentStatus: 'confirmed' }),
    acceptSuggestion: vi
      .fn()
      .mockResolvedValue({ ...item, assignmentStatus: 'confirmed' }),
    unassignItem: vi.fn().mockResolvedValue(item),
    uploadPhoto: vi.fn().mockResolvedValue({
      id: 'photo-1',
      contentType: 'image/png',
      contentLength: 1024,
      width: 512,
      height: 512,
      retentionState: 'active',
      analysisStatus: null,
      retainUntil: '2026-02-01T00:00:00Z',
      createdAt: '2026-01-01T00:00:00Z',
      updatedAt: '2026-01-01T00:00:00Z',
    }),
    startAnalysis: vi.fn().mockResolvedValue(completedAnalysis),
    uploadAndAnalyze: vi.fn().mockResolvedValue(completedAnalysis),
    getAnalysis: vi.fn().mockResolvedValue(completedAnalysis),
    cancelAnalysis: vi.fn().mockResolvedValue({
      ...completedAnalysis,
      status: 'cancelled',
      itemIds: [],
    }),
    confirmAnalysis: vi.fn().mockResolvedValue({
      ...completedAnalysis,
      itemIds: ['item-1'],
      detections: completedAnalysis.detections.map((detection) => ({
        ...detection,
        reviewStatus: 'accepted',
        reviewedName: detection.name,
        reviewedDescription: detection.description,
        reviewedCategory: detection.category,
        reviewedQuantity: detection.quantity,
        selectedContainerId: detection.suggestedContainerId,
        resultingItemId: 'item-1',
      })),
    }),
    getItems: vi.fn().mockResolvedValue([item]),
    getPhotoContent: vi.fn().mockResolvedValue(new Blob(['photo'])),
    getItemCrop: vi.fn().mockResolvedValue(new Blob(['crop'])),
  }
}

test('creates a container from the webpage', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  const nameInputs = screen.getAllByLabelText('Name')
  await user.type(nameInputs[0], 'Garage shelf')
  await user.click(screen.getByRole('button', { name: 'Add container' }))

  await waitFor(() =>
    expect(api.createContainer).toHaveBeenCalledWith(
      expect.objectContaining({ name: 'Garage shelf' }),
    ),
  )
  expect(await screen.findByRole('status')).toHaveTextContent(
    'Container created.',
  )
})

test('searches inventory and assigns an item', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  await screen.findByText('Tape')
  await user.type(
    screen.getByRole('textbox', { name: 'Search inventory' }),
    'tape',
  )
  await user.click(screen.getByRole('button', { name: 'Search' }))
  await waitFor(() => expect(api.listItems).toHaveBeenCalledWith('tape'))

  await user.selectOptions(
    screen.getByRole('combobox', { name: 'Container for Tape' }),
    'container-1',
  )
  await waitFor(() =>
    expect(api.assignItem).toHaveBeenCalledWith('item-1', 'container-1'),
  )
})

test('filters unassigned inventory across search and pagination', async () => {
  const user = userEvent.setup()
  const api = createApi()
  vi.mocked(api.listItems).mockImplementation(async (_search, token, status) => ({
    items: status === 'unassigned'
      ? [{ ...item, id: token ? 'item-2' : item.id, name: token ? 'Cable' : item.name }]
      : [item],
    continuationToken: status === 'unassigned' && !token ? 'next-page' : null,
  }))
  render(<InventoryApp api={api} />)

  await screen.findByText('Tape')
  await user.selectOptions(screen.getByLabelText('Inventory filter'), 'unassigned')
  await screen.findByRole('heading', { name: 'Unassigned inventory' })
  await waitFor(() =>
    expect(api.listItems).toHaveBeenCalledWith('', null, 'unassigned'),
  )
  await user.type(screen.getByLabelText('Search inventory'), 'tape')
  await user.click(screen.getByRole('button', { name: 'Search' }))
  await waitFor(() =>
    expect(api.listItems).toHaveBeenCalledWith('tape', null, 'unassigned'),
  )
  await user.click(await screen.findByRole('button', { name: 'Load 100 more' }))
  await screen.findByText('Cable')
  expect(api.listItems).toHaveBeenCalledWith('tape', 'next-page', 'unassigned')
  await user.selectOptions(screen.getByLabelText('Inventory filter'), '')
  await screen.findByRole('heading', { name: 'All inventory' })
  await waitFor(() => expect(api.listItems).toHaveBeenLastCalledWith(''))
})

test('opens a container-specific inventory view', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  await user.click(screen.getByRole('button', { name: 'View items' }))

  await waitFor(() =>
    expect(api.listContainerItems).toHaveBeenCalledWith(
      'container-1',
      '',
    ),
  )
  expect(
    screen.getByRole('button', { name: 'View all inventory' }),
  ).toBeInTheDocument()
})

test('edits an inventory item', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  const itemRow = (await screen.findByText('Tape')).closest('article')
  expect(itemRow).not.toBeNull()
  await user.click(within(itemRow!).getByRole('button', { name: 'Edit' }))
  const nameInputs = screen.getAllByLabelText('Name')
  await user.clear(nameInputs[1])
  await user.type(nameInputs[1], 'Packing tape')
  await user.click(screen.getByRole('button', { name: 'Save item' }))

  await waitFor(() =>
    expect(api.updateItem).toHaveBeenCalledWith(
      'item-1',
      expect.objectContaining({ name: 'Packing tape' }),
    ),
  )
  expect(await screen.findByRole('status')).toHaveTextContent('Item updated.')
})

test('shows a conflict message from a failed mutation', async () => {
  const user = userEvent.setup()
  const api = createApi()
  vi.mocked(api.deleteItem).mockRejectedValue(
    new ApiError('The item is still referenced.', 409),
  )
  render(<InventoryApp api={api} />)

  const itemRow = (await screen.findByText('Tape')).closest('article')
  expect(itemRow).not.toBeNull()
  await user.click(within(itemRow!).getByRole('button', { name: 'Delete' }))

  expect(await screen.findByRole('alert')).toHaveTextContent(
    'Conflict: The item is still referenced.',
  )
})

test('shows a stale-record message', async () => {
  const user = userEvent.setup()
  const api = createApi()
  vi.mocked(api.updateItem).mockRejectedValue(
    new ApiError('The resource changed.', 412),
  )
  render(<InventoryApp api={api} />)

  const itemRow = (await screen.findByText('Tape')).closest('article')
  expect(itemRow).not.toBeNull()
  await user.click(within(itemRow!).getByRole('button', { name: 'Edit' }))
  await user.click(screen.getByRole('button', { name: 'Save item' }))

  expect(await screen.findByRole('alert')).toHaveTextContent(
    'This record changed elsewhere. Refresh and try again.',
  )
})

test('uploads a photo and starts analysis for later review', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  const file = new File(['image'], 'inventory.png', {
    type: 'image/png',
  })
  await user.upload(screen.getByLabelText('Photo'), file)
  await user.click(
    screen.getByRole('button', { name: 'Upload and analyze' }),
  )

  await waitFor(() => expect(api.uploadPhoto).toHaveBeenCalledWith(
    file,
    expect.any(String),
  ))
  expect(api.startAnalysis).toHaveBeenCalledWith(
    'photo-1',
    expect.any(String),
  )
  expect(await screen.findByText('Analysis completed')).toBeInTheDocument()
  expect(screen.getByRole('button', { name: 'Confirm inventory' }))
    .toBeInTheDocument()
})

test('uses convenience workflow for an explicitly selected container', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  const file = new File(['image'], 'inventory.png', {
    type: 'image/png',
  })
  await user.upload(screen.getByLabelText('Photo'), file)
  await user.selectOptions(
    screen.getByLabelText(
      'Preselect a container for review (optional)',
    ),
    'container-1',
  )
  await user.click(
    screen.getByRole('button', { name: 'Upload and analyze' }),
  )

  await waitFor(() =>
    expect(api.uploadAndAnalyze).toHaveBeenCalledWith(
      'container-1',
      file,
      expect.any(String),
    ),
  )
  expect(api.uploadPhoto).not.toHaveBeenCalled()
})

test('cancels a queued analysis from the webpage', async () => {
  const user = userEvent.setup()
  const api = createApi()
  vi.mocked(api.startAnalysis).mockResolvedValue({
    ...completedAnalysis,
    status: 'queued',
    itemIds: [],
    completedAt: null,
  })
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  await user.upload(
    screen.getByLabelText('Photo'),
    new File(['image'], 'inventory.png', { type: 'image/png' }),
  )
  await user.click(
    screen.getByRole('button', { name: 'Upload and analyze' }),
  )
  await user.click(
    await screen.findByRole('button', { name: 'Cancel analysis' }),
  )

  await waitFor(() =>
    expect(api.cancelAnalysis).toHaveBeenCalledWith('analysis-1'),
  )
  expect(await screen.findByText('Analysis cancelled')).toBeInTheDocument()
})

test('corrects and confirms a detection before inventory creation', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  await user.upload(
    screen.getByLabelText('Photo'),
    new File(['image'], 'inventory.png', { type: 'image/png' }),
  )
  await user.click(
    screen.getByRole('button', { name: 'Upload and analyze' }),
  )
  const detectionName = await screen.findByDisplayValue('Tape')
  await user.clear(detectionName)
  await user.type(detectionName, 'Packing tape')
  await user.click(screen.getByRole('button', { name: 'Confirm inventory' }))

  await waitFor(() =>
    expect(api.confirmAnalysis).toHaveBeenCalledWith(
      'analysis-1',
      [
        expect.objectContaining({
          id: 'detection-1',
          accepted: true,
          name: 'Packing tape',
          containerId: 'container-1',
          boundingBox: completedAnalysis.detections[0].reviewedBoundingBox,
        }),
      ],
    )
  )
})

test('preserves Chinese item names and descriptions during review', async () => {
  const user = userEvent.setup()
  const api = createApi()
  const name = 'USB-C \u6570\u636e\u7ebf'
  const description = '\u9ed1\u8272\u7f16\u7ec7 USB-C \u6570\u636e\u7ebf'
  vi.mocked(api.startAnalysis).mockResolvedValue({
    ...completedAnalysis,
    detections: [{ ...completedAnalysis.detections[0], name, description }],
  })
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  await user.upload(
    screen.getByLabelText('Photo'),
    new File(['image'], 'inventory.png', { type: 'image/png' }),
  )
  await user.click(screen.getByRole('button', { name: 'Upload and analyze' }))

  expect(await screen.findByDisplayValue(name)).toBeInTheDocument()
  expect(screen.getByDisplayValue(description)).toBeInTheDocument()
  await user.click(screen.getByRole('button', { name: 'Confirm inventory' }))

  await waitFor(() =>
    expect(api.confirmAnalysis).toHaveBeenCalledWith(
      'analysis-1',
      [expect.objectContaining({ name, description })],
    ),
  )
})

test('edits a reviewed bounding box before confirmation', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  await user.upload(
    screen.getByLabelText('Photo'),
    new File(['image'], 'inventory.png', { type: 'image/png' }),
  )
  await user.click(
    screen.getByRole('button', { name: 'Upload and analyze' }),
  )
  const box = await screen.findByRole('button', {
    name: 'Move crop for Tape',
  })
  expect(box).toHaveStyle({ left: '10%', top: '20%', width: '40%', height: '30%' })
  expect(screen.queryByRole('spinbutton', { name: 'x for Tape' })).not.toBeInTheDocument()
  box.focus()
  await user.keyboard('{ArrowRight}')
  expect(box).toHaveStyle({ left: '11%' })
  screen.getByRole('button', { name: 'Resize crop for Tape' }).focus()
  await user.keyboard('{ArrowDown}')
  expect(box).toHaveStyle({ height: '31%' })
  await user.click(screen.getByRole('button', { name: 'Confirm inventory' }))

  await waitFor(() =>
    expect(api.confirmAnalysis).toHaveBeenCalledWith(
      'analysis-1',
      [
        expect.objectContaining({
          boundingBox: expect.objectContaining({ x: 0.11, height: 0.31 }),
        }),
      ],
    ),
  )
})

test('displays a confirmed crop in inventory', async () => {
  const api = createApi()
  vi.mocked(api.listItems).mockResolvedValue({
    items: [{ ...item, hasCrop: true }],
    continuationToken: null,
  })
  const createObjectUrl = vi.fn().mockReturnValue('blob:crop')
  Object.defineProperty(URL, 'createObjectURL', {
    configurable: true,
    value: createObjectUrl,
  })
  Object.defineProperty(URL, 'revokeObjectURL', {
    configurable: true,
    value: vi.fn(),
  })

  render(<InventoryApp api={api} />)

  expect(await screen.findByAltText('Tape crop')).toHaveAttribute(
    'src',
    'blob:crop',
  )
  expect(api.getItemCrop).toHaveBeenCalledWith('item-1')
  expect(createObjectUrl).toHaveBeenCalled()
  expect(
    screen.getByRole('link', { name: 'View full-size photo for Tape' }),
  ).toHaveAttribute('href', 'blob:crop')
  expect(
    screen.getByRole('link', { name: 'View full-size photo for Tape' }),
  ).toHaveAttribute('target', '_blank')
})

test('keeps the crop visible when an item is unassigned in all inventory', async () => {
  const user = userEvent.setup()
  const api = createApi()
  const assigned = {
    ...item,
    hasCrop: true,
    containerId: container.id,
    assignmentStatus: 'confirmed' as const,
  }
  vi.mocked(api.listItems)
    .mockResolvedValueOnce({ items: [assigned], continuationToken: null })
    .mockResolvedValue({
      items: [{ ...assigned, containerId: null, assignmentStatus: 'unassigned' }],
      continuationToken: null,
    })
  render(<InventoryApp api={api} />)

  await screen.findByAltText('Tape crop')
  await user.selectOptions(screen.getByLabelText('Container for Tape'), '')
  expect(await screen.findByRole('status')).toHaveTextContent('Item unassigned.')
  await waitFor(() =>
    expect(screen.getByLabelText('Container for Tape')).toHaveValue(''),
  )
  expect(screen.getByAltText('Tape crop')).toHaveAttribute('src', 'blob:photo')
  expect(api.unassignItem).toHaveBeenCalledWith(item.id)
  expect(api.getItemCrop).toHaveBeenCalledTimes(1)
  expect(URL.revokeObjectURL).not.toHaveBeenCalled()
})

test('rejects a false-positive detection before inventory creation', async () => {
  const user = userEvent.setup()
  const api = createApi()
  render(<InventoryApp api={api} />)

  await screen.findByRole('heading', { name: 'Office' })
  await user.upload(
    screen.getByLabelText('Photo'),
    new File(['image'], 'inventory.png', { type: 'image/png' }),
  )
  await user.click(
    screen.getByRole('button', { name: 'Upload and analyze' }),
  )
  await user.click(await screen.findByRole('checkbox', {
    name: 'Add to inventory',
  }))
  await user.click(screen.getByRole('button', { name: 'Confirm inventory' }))

  await waitFor(() =>
    expect(api.confirmAnalysis).toHaveBeenCalledWith(
      'analysis-1',
      [
        expect.objectContaining({
          id: 'detection-1',
          accepted: false,
        }),
      ],
    ),
  )
})
