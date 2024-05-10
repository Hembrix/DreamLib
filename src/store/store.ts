import { configureStore } from "@reduxjs/toolkit";
import { getTitleApi } from "../components/services/GetTitle"; 
import { getTitleListApi } from "../components/services/GetTitleList"; 

export const store = configureStore({
    reducer: {
        [getTitleApi.reducerPath]: getTitleApi.reducer,
        [getTitleListApi.reducerPath]: getTitleListApi.reducer
    },
    middleware: (getDefaultMiddleware) => 
        getDefaultMiddleware().concat(getTitleApi.middleware, getTitleListApi.middleware)
})
