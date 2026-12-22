import { useDataFeedTypes } from '../../hooks/use-data-feeds'

/** The name of a feed type, as the server lists it. */
export function DataFeedTypeLabel({ type }: { type: string }) {
  const { data } = useDataFeedTypes()
  return <>{data?.data.find((entry) => entry.type === type)?.label ?? type}</>
}
