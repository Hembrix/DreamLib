import { createApi, fetchBaseQuery } from "@reduxjs/toolkit/query/react";
import { TitleListInterface } from "../interface/TitleListInterface";

export const getTitleListApi = createApi({
  reducerPath: 'getTitleListApi',
  baseQuery: fetchBaseQuery({
    baseUrl: 'http://127.0.0.1:8000'
  }),
  endpoints: build => ({
    GetTitleList: build.query<TitleListInterface, void>({
      query: () => ({
        url: 'api/home-detail/'
      })
    })
  })    
})

export const { useGetTitleListQuery } = getTitleListApi;
