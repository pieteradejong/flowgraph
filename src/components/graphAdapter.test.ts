import { describe, expect, it } from 'vitest';
import { createEdge, createNode, emptyGraph } from '../domain/graphMutations';
import { step } from '../domain/simulation';
import type { Graph } from '../domain/types';
import { toReactFlowNodes } from './graphAdapter';

/** source → a → b, plus b → a: the loop a user can draw in two drags. */
const loopedGraph = (): Graph => {
  let g = createNode(emptyGraph, 'source');
  g = createNode(g, 'processor');
  g = createNode(g, 'processor');
  const [source, a, b] = g.nodes.map((n) => n.id) as [string, string, string];
  g = createEdge(g, source, a);
  g = createEdge(g, a, b);
  return createEdge(g, b, a);
};

describe('toReactFlowNodes', () => {
  it('lays out a chain left to right', () => {
    let g = createNode(emptyGraph, 'source');
    g = createNode(g, 'sink');
    const [source, sink] = g.nodes.map((n) => n.id) as [string, string];
    const nodes = toReactFlowNodes(createEdge(g, source, sink), null);
    expect(nodes[0]!.position.x).toBeLessThan(nodes[1]!.position.x);
  });

  it('finishes on a graph with a loop', () => {
    const nodes = toReactFlowNodes(step(loopedGraph()), null);
    expect(nodes).toHaveLength(3);
    nodes.forEach((n) => expect(Number.isFinite(n.position.x)).toBe(true));
  });
});
